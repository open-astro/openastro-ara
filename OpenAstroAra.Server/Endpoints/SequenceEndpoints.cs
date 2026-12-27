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
using System;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Endpoints;

/// <summary>
/// Phase 7 sequence-endpoint registration per PORT_PLAYBOOK.md §10.7.
///
/// All handlers return 501 NotImplemented stubs with an RFC 7807 Problem
/// body until the corresponding service implementations land. Each route
/// declares its intended request + response DTOs via the .Accepts<T>() /
/// .Produces<T>() / .ProducesProblem() helpers so the generated OpenAPI
/// surface lists the real schemas — WILMA client codegen can target the
/// full Phase 7 contract today even though every handler is a stub.
/// </summary>
public static class SequenceEndpoints {


    private static IResult NotImplementedStub(string endpoint, string section) =>
        Results.Problem(
            type: "https://openastro.net/errors/not-implemented",
            title: "Endpoint not yet implemented",
            statusCode: StatusCodes.Status501NotImplemented,
            detail: $"{endpoint} is part of Phase 7's incremental implementation ({section}). Stub registered so the OpenAPI surface is stable; service wiring lands per area.");

    /// <summary>§38 — a live executor owns this sequence's file; mutations are
    /// refused until the run reaches a terminal state (stop/abort it first).</summary>
    private static IResult RunActiveProblem(Guid id, string verb) =>
        Results.Problem(
            type: "https://openastro.net/errors/sequence-run-active",
            title: "Sequence has an active run",
            statusCode: StatusCodes.Status409Conflict,
            detail: $"Sequence {id} cannot be {verb} while its run is active. Stop or abort the run first.");

    /// <summary>§38.9 — map a live-edit outcome to its HTTP shape. Refusals ride
    /// RFC 7807 problems whose <c>type</c> distinguishes "no run" / "not mutable" /
    /// "item started" so the client can render the right affordance.</summary>
    private static IResult LiveEditResultToHttp(Guid id, SequenceLiveEditResult result) => result.Outcome switch {
        SequenceLiveEditOutcome.Applied => Results.Ok(result.Sequence),
        SequenceLiveEditOutcome.NoActiveRun => Results.Problem(
            type: "https://openastro.net/errors/sequence-run-not-active",
            title: "Sequence has no active run",
            statusCode: StatusCodes.Status409Conflict,
            detail: $"Sequence {id}: {result.Reason}"),
        SequenceLiveEditOutcome.RunNotMutable => Results.Problem(
            type: "https://openastro.net/errors/sequence-run-not-mutable",
            title: "Run is not accepting live edits",
            statusCode: StatusCodes.Status409Conflict,
            detail: $"Sequence {id}: {result.Reason}"),
        SequenceLiveEditOutcome.ItemAlreadyStarted => Results.Problem(
            type: "https://openastro.net/errors/sequence-item-already-started",
            title: "Item has already started",
            statusCode: StatusCodes.Status409Conflict,
            detail: $"Sequence {id}: {result.Reason}"),
        SequenceLiveEditOutcome.PlanChanged => Results.Problem(
            type: "https://openastro.net/errors/sequence-plan-changed",
            title: "The plan changed",
            statusCode: StatusCodes.Status409Conflict,
            detail: $"Sequence {id}: {result.Reason}"),
        SequenceLiveEditOutcome.InvalidPath or SequenceLiveEditOutcome.InvalidItem =>
            Results.UnprocessableEntity(new { error = result.Reason }),
        _ => Results.Problem(
            type: "https://openastro.net/errors/sequence-live-edit-persist-failed",
            title: "Live edit could not be persisted",
            statusCode: StatusCodes.Status500InternalServerError,
            detail: $"Sequence {id}: {result.Reason}"),
    };

    /// <summary>§38.9 — parse a `?path=1,2` child-index path; null on any
    /// non-integer/negative segment or an empty string.</summary>
    private static int[]? ParseIndexPath(string raw) {
        var parts = raw.Split(',', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length == 0) return null;
        var result = new int[parts.Length];
        for (var i = 0; i < parts.Length; i++) {
            if (!int.TryParse(parts[i], out var idx) || idx < 0) return null;
            result[i] = idx;
        }
        return result;
    }

    /// <summary>The body of <c>POST /sequences/{id}/start</c>: refused (ADR 0022) as <c>bahtinov-focus-active</c> while the
    /// Bahtinov readout runs (#1299 — never image through the mask), as <c>another-routine-running</c> while guide darks are
    /// built (#2321 — a plan never waits for a build), as <c>storage-unavailable</c> or <c>storage-full</c>
    /// when there is nowhere to save the frames (the store drive is not
    /// mounted, or the disk is full under an abort/pause policy — 2026-10-16 a run started without its
    /// drive and failed every frame), as <c>mount-position-unverified</c> when the plan moves the mount
    /// and the mount's position is unverified and no run of it is under way (2026-12-03 a run started, its go-to was refused, the only target
    /// was skipped and the run read "Completed"; the refusal says to press Home), as <c>another-plan-running</c> while the
    /// run of another plan is not over (#1185, decided by <c>StartAsync</c> itself), else the run starts (202).</summary>
    internal static async Task<IResult> StartSequenceAsync(Guid id, SequenceStartRequestDto request, string? key,
            ISequencerService svc, IBahtinovFocusService bahtinov, ICameraService camera, CancellationToken ct,
            IEquipmentIdentityReconciler? identity = null, ITelescopeService? telescope = null, GuideDarksService? darks = null) {
        BahtinovFocusEndpoints.ThrowIfMaskOn(bahtinov, "starting a sequence");
        darks?.ThrowIfBuilding("A plan can't start");
        if (camera.StoreRefusal() is { } noStore) {
            throw noStore;
        }
        // #1362 — a swap made since the devices connected is caught before the first frame: the profile's
        // driver-reported facts and the derived calibrations are current when the run reads them. It can take
        // seconds, so it comes before the checks: another plan's run may end meanwhile (#1185).
        if (identity is not null) {
            await identity.ReconcileConnectedAsync(ct).ConfigureAwait(false);
        }
        // A Start on a run that is already under way (a second press, or a retry with the same Idempotency-Key whose
        // first reply was lost) gets StartAsync's 202 replay: the pose check below is for a run that would begin now.
        // While another plan's run is, StartAsync refuses by that plan's name: "press Home" would move the mount under it.
        // Flats that Ara started by itself hold nothing back: this run would end them and begin, so the pose is checked.
        // Then the pose: a trusted or disconnected mount never loads the plan. NINA asks "start anyway?" over its
        // validation issues; here every go-to, park and Find Home of the run would be refused, so Start refuses
        // instead, with the go-to's own answer (as the no-disk check above and Polar Align's start do).
        if (telescope is not null && !svc.StartBeginsNothing(id)
                && await telescope.PositionUnverifiedRefusalAsync(ct).ConfigureAwait(false) is { } unverified
                && await svc.PlanMovesMountAsync(id, ct).ConfigureAwait(false)) {
            throw unverified;
        }
        return Results.Accepted(value: await svc.StartAsync(id, request, key, ct));
    }

    public static IEndpointRouteBuilder MapSequenceEndpoints(this IEndpointRouteBuilder app) {
        var seq = app.MapGroup("/api/v1/sequences").WithTags("Sequences");

        // Phase 13.13 — CRUD wired to ISequenceService (in-memory placeholder).
        seq.MapGet("",
                async (int? limit, string? cursor, ISequenceService svc, CancellationToken ct) =>
                    Results.Ok(await svc.ListAsync(limit ?? 50, cursor, ct)))
           .Produces<CursorPage<SequenceListItemDto>>(StatusCodes.Status200OK)
           .WithName("ListSequences");

        seq.MapGet("/{id:guid}", async (Guid id, ISequenceService svc, CancellationToken ct) => {
            var dto = await svc.GetAsync(id, ct);
            return dto is null ? Results.NotFound() : Results.Ok(dto);
        })
           .Produces<SequenceDto>(StatusCodes.Status200OK)
           .ProducesProblem(StatusCodes.Status404NotFound)
           .WithName("GetSequence");

        seq.MapPost("",
                async ([FromBody] SequenceCreateRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, ISequenceService svc, CancellationToken ct) => {
                    var (valid, reason) = SequenceSchemaValidator.Validate(request.Body);
                    if (!valid) return Results.UnprocessableEntity(new { error = reason });
                    var dto = await svc.CreateAsync(request, key, ct);
                    return Results.Created($"/api/v1/sequences/{dto.Id}", dto);
                })
           .Accepts<SequenceCreateRequestDto>("application/json")
           .Produces<SequenceDto>(StatusCodes.Status201Created)
           .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
           .WithName("CreateSequence");

        // §38.5 dry-run validation: run a raw body through the schema validator
        // without persisting. Always 200 — the body reports valid/reason, so the
        // editor can surface a problem before the user saves or runs.
        seq.MapPost("/validate",
                (SequenceValidateRequestDto request) => {
                    var (valid, reason) = SequenceSchemaValidator.Validate(request.Body);
                    return Results.Ok(new SequenceValidationResultDto(valid, reason));
                })
           .Accepts<SequenceValidateRequestDto>("application/json")
           .Produces<SequenceValidationResultDto>(StatusCodes.Status200OK)
           .WithName("ValidateSequence");

        seq.MapPatch("/{id:guid}",
                async (Guid id, [FromBody] SequenceUpdateRequestDto request, ISequenceService svc, CancellationToken ct) => {
                    // §38.5: only validate Body if it's being updated (PATCH semantics —
                    // null Body means "leave existing body unchanged").
                    if (request.Body.HasValue) {
                        var (valid, reason) = SequenceSchemaValidator.Validate(request.Body.Value);
                        if (!valid) return Results.UnprocessableEntity(new { error = reason });
                    }
                    var result = await svc.UpdateAsync(id, request, ct);
                    if (result.RunActive) return RunActiveProblem(id, "updated");
                    return result.Sequence is null ? Results.NotFound() : Results.Ok(result.Sequence);
                })
           .Accepts<SequenceUpdateRequestDto>("application/json")
           .Produces<SequenceDto>(StatusCodes.Status200OK)
           .ProducesProblem(StatusCodes.Status404NotFound)
           .ProducesProblem(StatusCodes.Status409Conflict)
           .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
           .WithName("UpdateSequence");

        seq.MapDelete("/{id:guid}",
                async (Guid id, ISequenceService svc, CancellationToken ct) =>
                    await svc.DeleteAsync(id, ct) switch {
                        SequenceDeleteResult.Deleted => Results.NoContent(),
                        SequenceDeleteResult.RunActive => RunActiveProblem(id, "deleted"),
                        _ => Results.NotFound(),
                    })
           .Produces(StatusCodes.Status204NoContent)
           .ProducesProblem(StatusCodes.Status404NotFound)
           .ProducesProblem(StatusCodes.Status409Conflict)
           .WithName("DeleteSequence");

        // Phase 13.13 — Lifecycle wired to ISequencerService.
        seq.MapGet("/{id:guid}/state",
                async (Guid id, ISequencerService svc, CancellationToken ct) => {
                    var state = await svc.GetRunStateAsync(id, ct);
                    return state is null ? Results.NotFound() : Results.Ok(state);
                })
           .Produces<SequenceRunStateDto>(StatusCodes.Status200OK)
           .ProducesProblem(StatusCodes.Status404NotFound)
           .WithName("GetSequenceState");

        seq.MapGet("/{id:guid}/plan",
                async (Guid id, ISequencerService svc, CancellationToken ct) => {
                    var plan = await svc.GetPlanAsync(id, ct);
                    return plan is null ? Results.NotFound() : Results.Ok(plan);
                })
           .Produces<SequencePlanDto>(StatusCodes.Status200OK)
           .ProducesProblem(StatusCodes.Status404NotFound)
           .WithName("GetSequencePlan");

        seq.MapPost("/{id:guid}/start",
                (Guid id, [FromBody] SequenceStartRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, ISequencerService svc, IBahtinovFocusService bahtinov, ICameraService camera, IEquipmentIdentityReconciler identity, ITelescopeService telescope, GuideDarksService darks, CancellationToken ct) =>
                    StartSequenceAsync(id, request, key, svc, bahtinov, camera, ct, identity, telescope, darks))
           .Accepts<SequenceStartRequestDto>("application/json")
           .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
           .ProducesProblem(StatusCodes.Status409Conflict)
           .WithDescription("A 409 problem carries a stable `reason` (ADR 0022): `bahtinov-focus-active`, `another-routine-running` (with `routine` `guide_darks`, or `guide_darks_put_back` while Ara puts back what a build changed), `storage-unavailable`, `storage-full` (with `free_gb`), `mount-position-unverified` or `another-plan-running` (with `running_sequence_id`, `running_sequence_name` and `running_state`). One plan runs at a time: a run counts until it is over, also while it is paused, waits for the person or is stopping. Flats that the rig started by itself after a night (`gives_way`) do not count: the plan ends them and then begins. A start of the plan that runs is accepted and starts nothing.")
           .WithName("StartSequence");

        // #2172 — the body is optional: absent = pause now (the exposure in progress stops and is taken
        // again on Resume); after_frame = true lets that exposure finish and be filed first.
        seq.MapPost("/{id:guid}/pause",
                async (Guid id, [FromBody] SequencePauseRequestDto? request, [FromHeader(Name = "Idempotency-Key")] string? key, ISequencerService svc, CancellationToken ct) =>
                    Results.Accepted(value: await svc.PauseAsync(id, request?.AfterFrame == true, key, ct)))
           .Accepts<SequencePauseRequestDto>("application/json")
           .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
           .ProducesProblem(StatusCodes.Status409Conflict)
           .WithName("PauseSequence");

        // §38.10 — the body is optional: absent = defaults (re-center when the
        // run is still on the target it paused on, no refocus), so pre-§38.10
        // clients keep working and gain the pointing refinement.
        seq.MapPost("/{id:guid}/resume",
                async (Guid id, [FromBody] SequenceResumeRequestDto? request, [FromHeader(Name = "Idempotency-Key")] string? key, ISequencerService svc, CancellationToken ct) =>
                    Results.Accepted(value: await svc.ResumeAsync(id, request, key, ct)))
           .Accepts<SequenceResumeRequestDto>("application/json")
           .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
           .ProducesProblem(StatusCodes.Status409Conflict)
           .WithDescription("The 409 problem carries the `reason` `dome-not-open` (ADR 0022): the bad weather paused the run, and the dome does not read fully open. `dome` is what it reads: `closed`, `not_fully_open` or `not_seen`, or `still_unsafe` while the conditions read unsafe. `camera-turn-not-asked`: `keep_camera_angle` for a run that has no `camera_turn`.")
           .WithName("ResumeSequence");

        // §38 — skip whatever the run is currently executing (e.g. a target that's no longer
        // well-positioned in the sky), advancing the sequence to the next item.
        seq.MapPost("/{id:guid}/skip-current",
                async (Guid id, [FromHeader(Name = "Idempotency-Key")] string? key, ISequencerService svc, CancellationToken ct) =>
                    Results.Accepted(value: await svc.SkipAsync(id, key, ct)))
           .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
           .ProducesProblem(StatusCodes.Status409Conflict)
           .WithName("SkipCurrentSequence");

        // "Skip this target": the whole target ends (a cloud, a tree), not only the frame in hand.
        seq.MapPost("/{id:guid}/skip-target",
                async (Guid id, [FromHeader(Name = "Idempotency-Key")] string? key, ISequencerService svc, CancellationToken ct) =>
                    Results.Accepted(value: await svc.SkipTargetAsync(id, key, ct)
                        ?? throw new RefusalException(RefusalCatalog.NoTargetInHand,
                            "The plan is not on a target right now, so there is none to skip.")))
           .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
           .ProducesProblem(StatusCodes.Status409Conflict)
           .WithDescription("The 409 problem carries the `reason` `no-target-in-hand` (ADR 0022).")
           .WithName("SkipTarget");

        // §38.9 — live mid-run editing: add / remove / reorder PENDING items while
        // the run executes. Positions at/above the running item are locked; the
        // stored body is updated in the same operation (file == executing plan).
        seq.MapPost("/{id:guid}/run/items",
                async (Guid id, [FromBody] SequenceRunItemAddRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, ISequencerService svc, CancellationToken ct) =>
                    LiveEditResultToHttp(id, await svc.AddRunItemAsync(id, request, key, ct)))
           .Accepts<SequenceRunItemAddRequestDto>("application/json")
           .Produces<SequenceDto>(StatusCodes.Status200OK)
           .ProducesProblem(StatusCodes.Status409Conflict)
           .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
           .WithName("AddRunItem");

        // The item address rides the query string (`?path=1,2`), not a body —
        // DELETE bodies are dropped by some intermediaries/client stacks
        // (review #871 r4), and a child-index path is trivially query-encodable.
        seq.MapDelete("/{id:guid}/run/items",
                async (Guid id, [FromQuery] string path, [FromHeader(Name = "Idempotency-Key")] string? key, ISequencerService svc, CancellationToken ct) => {
                    var parsed = ParseIndexPath(path);
                    if (parsed is null) {
                        return Results.UnprocessableEntity(new { error = "path must be a comma-separated list of child indices, e.g. ?path=1,2" });
                    }
                    return LiveEditResultToHttp(id, await svc.RemoveRunItemAsync(id, new SequenceRunItemRemoveRequestDto(parsed), key, ct));
                })
           .Produces<SequenceDto>(StatusCodes.Status200OK)
           .ProducesProblem(StatusCodes.Status409Conflict)
           .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
           .WithName("RemoveRunItem");

        seq.MapPost("/{id:guid}/run/items/move",
                async (Guid id, [FromBody] SequenceRunItemMoveRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, ISequencerService svc, CancellationToken ct) =>
                    LiveEditResultToHttp(id, await svc.MoveRunItemAsync(id, request, key, ct)))
           .Accepts<SequenceRunItemMoveRequestDto>("application/json")
           .Produces<SequenceDto>(StatusCodes.Status200OK)
           .ProducesProblem(StatusCodes.Status409Conflict)
           .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
           .WithName("MoveRunItem");

        // #2168 — change settings on the live run (NINA: later steps use the new values).
        seq.MapPost("/{id:guid}/run/fields",
                async (Guid id, [FromBody] SequenceRunFieldsRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, ISequencerService svc, CancellationToken ct) =>
                    LiveEditResultToHttp(id, await svc.SetRunFieldsAsync(id, request, key, ct)))
           .Accepts<SequenceRunFieldsRequestDto>("application/json")
           .Produces<SequenceDto>(StatusCodes.Status200OK)
           .ProducesProblem(StatusCodes.Status409Conflict)
           .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
           .WithName("SetRunFields");

        seq.MapPost("/{id:guid}/abort",
                async (Guid id, [FromHeader(Name = "Idempotency-Key")] string? key, ISequencerService svc, CancellationToken ct) =>
                    Results.Accepted(value: await svc.AbortAsync(id, key, ct)))
           .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
           .WithName("AbortSequence");

        seq.MapPost("/{id:guid}/stop",
                async (Guid id, [FromHeader(Name = "Idempotency-Key")] string? key, ISequencerService svc, CancellationToken ct) =>
                    Results.Accepted(value: await svc.StopAsync(id, key, ct)))
           .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
           .WithName("StopSequence");

        seq.MapPost("/{id:guid}/stop-after-frame",
                async (Guid id, [FromHeader(Name = "Idempotency-Key")] string? key, ISequencerService svc, CancellationToken ct) =>
                    Results.Accepted(value: await svc.StopAfterFrameAsync(id, key, ct)))
           .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
           .WithName("StopSequenceAfterFrame");


        // Phase 13.15 — Templates (§38.6, §38.7) wired to ISequenceTemplateService.
        seq.MapGet("/templates",
                async (ISequenceTemplateService svc, CancellationToken ct) =>
                    Results.Ok(await svc.ListAsync(ct)))
           .Produces<IReadOnlyList<SequenceTemplateDto>>(StatusCodes.Status200OK)
           .WithName("ListSequenceTemplates");

        seq.MapPost("/templates/{name}/instantiate",
                async (string name, [FromBody] TemplateInstantiateRequestDto request, ISequenceTemplateService svc, CancellationToken ct) => {
                    // Convert unknown-template signals to 404 at the
                    // endpoint layer rather than coupling to a concrete
                    // service type — keeps the contract clean when the
                    // real ISequenceTemplateService impl lands.
                    try {
                        var dto = await svc.InstantiateAsync(name, request, ct);
                        return Results.Created($"/api/v1/sequences/{dto.Id}", dto);
                    } catch (KeyNotFoundException) {
                        return Results.NotFound();
                    } catch (TemplateBodyRefusedException ex) {
                        return Results.Problem(
                            title: "Template body refused",
                            statusCode: StatusCodes.Status422UnprocessableEntity,
                            detail: ex.Message);
                    }
                })
           .Accepts<TemplateInstantiateRequestDto>("application/json")
           .Produces<SequenceDto>(StatusCodes.Status201Created)
           .ProducesProblem(StatusCodes.Status404NotFound)
           .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
           .WithName("InstantiateSequenceTemplate");

        // POST /sequences/import was REMOVED (PORT_DECISIONS 2026-07-15, PR F):
        // the NINA translation is client-side Dart (lib/util/nina_import.dart) —
        // the file lives on the client machine, and the import lands through the
        // ordinary idempotent create (or an offline draft). The daemon still
        // LOADS NINA-flavoured bodies at run time via JsonCreationConverter.


        // Sharing (§70) — Phase 13.13 wired to ISequenceService.
        seq.MapPost("/{id:guid}/share-export",
                async (Guid id, ISequenceService svc, CancellationToken ct) => {
                    var share = await svc.ShareExportAsync(id, ct);
                    return share is null ? Results.NotFound() : Results.Ok(share);
                })
           .Produces<SequenceShareDto>(StatusCodes.Status200OK)
           .ProducesProblem(StatusCodes.Status404NotFound)
           .WithName("ShareExportSequence");

        // Phase 13.15 — Auto-flats decision (§48) wired to IAutoFlatsService.
        // Existence-check via ISequenceService first per the §48 contract —
        // matches the matching-flats/mosaic-panels pattern.
        seq.MapPost("/{id:guid}/auto-flats-decision",
                async (Guid id, [FromBody] AutoFlatsDecisionRequestDto request, [FromHeader(Name = "Idempotency-Key")] string? key, IAutoFlatsService svc, ISequenceService sequences, CancellationToken ct) => {
                    var sequence = await sequences.GetAsync(id, ct);
                    if (sequence is null) return Results.NotFound();
                    return Results.Accepted(value: await svc.ProvideDecisionAsync(id, request, key, ct));
                })
           .Accepts<AutoFlatsDecisionRequestDto>("application/json")
           .Produces<OperationAcceptedDto>(StatusCodes.Status202Accepted)
           .ProducesProblem(StatusCodes.Status404NotFound)
           .WithName("DecideAutoFlats");

        return app;
    }
}