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
using Microsoft.AspNetCore.Http.Metadata;
using Microsoft.AspNetCore.Routing;
using Microsoft.Extensions.DependencyInjection;
using OpenAstroAra.Profile;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Endpoints;

/// <summary>
/// §37 profile endpoints. Phase 12h.6a implements imaging-defaults
/// end-to-end (GET + PUT). Other sections (storage, notifications, site,
/// safety policies, autofocus, plate solve, etc) follow in 12h.6b-N — each
/// adds a section-specific DTO + endpoint pair on top of the same
/// <see cref="IProfileStore"/>.
///
/// The DTOs here mirror the WILMA client's settings notifiers field-for-
/// field, so a single PUT sends the entire section state in one round
/// trip — simpler than PATCH for v0.0.1 where every panel "Save" button
/// already holds the full state client-side.
/// </summary>
public static partial class ProfileEndpoints {
    private const string ProfilePrefix = "/api/v1/profile/";

    /// <summary>The section name <c>profile.updated</c> carries for a path: its first segment under
    /// <c>/api/v1/profile/</c> ("site", "filter-wheel", ...); null outside the group.</summary>
    private static string? SectionOf(string path) =>
        path.StartsWith(ProfilePrefix, StringComparison.OrdinalIgnoreCase) ? path[ProfilePrefix.Length..].Split('/')[0] : null;

    /// <summary>Runs the write, then publishes <c>profile.updated</c> with the section name (the first path segment
    /// under <c>/api/v1/profile/</c>) when it was a 2xx write. Reads, rejected writes (4xx) and thrown errors publish
    /// nothing. A failed publish never fails the write. While the write runs, the section is announced
    /// (<see cref="ProfileWriteScope"/>), so the daemon-write publisher does not send it a second time.</summary>
    internal static async ValueTask<object?> PublishUpdatedAfterWrite(
        HttpContext http, Func<ValueTask<object?>> next, IWsBroadcaster? ws) {
        var method = http.Request.Method;
        if (HttpMethods.IsGet(method) || HttpMethods.IsHead(method) || HttpMethods.IsOptions(method)
                || SectionOf(http.Request.Path.Value ?? string.Empty) is not { } section) {
            return await next();
        }
        object? result;
        using (ProfileWriteScope.Announce(section)) {
            result = await next();
        }
        var status = (result as IStatusCodeHttpResult)?.StatusCode ?? StatusCodes.Status200OK;
        if (ws is null || status < 200 || status >= 300) {
            return result;
        }
        await PublishSectionUpdatedAsync(ws, section);
        return result;
    }

    /// <summary>Publishes <c>profile.updated { section }</c>. Best-effort: the profile write already landed, so a
    /// dead broadcaster must not turn it into a failure.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "Best-effort broadcast after the write landed; the daemon-write path does not await it, so any exception, cancellation included, must stop here.")]
    internal static async Task PublishSectionUpdatedAsync(IWsBroadcaster ws, string section) {
        try {
            using var doc = System.Text.Json.JsonDocument.Parse(
                new System.Text.Json.Nodes.JsonObject { ["section"] = section }.ToJsonString());
            await ws.PublishAsync(Contracts.WsEvents.WsEventCatalog.ProfileUpdated, doc.RootElement.Clone(),
                CancellationToken.None);
        } catch (Exception) {
            // Includes OperationCanceledException: the daemon-write path fires this without awaiting it,
            // so nothing would observe a canceled task.
        }
    }

    /// <summary>#1807 — a section the daemon writes outside these routes publishes <c>profile.updated</c> too
    /// (<see cref="ProfileSectionChangePublisher"/>). Call right after <see cref="MapProfileEndpoints"/>: the route
    /// names are read from the mapped section routes here, once at startup. Reading the endpoint table rebuilds
    /// every mapped endpoint, so it must not land on the first writer's thread (camera connect, time sync).</summary>
    internal static ProfileSectionChangePublisher PublishDaemonProfileWrites(this IEndpointRouteBuilder app) =>
        new(app.ServiceProvider.GetRequiredService<IProfileStore>(),
            app.ServiceProvider.GetRequiredService<IWsBroadcaster>(),
            SectionRoutes(app.DataSources),
            app.ServiceProvider.GetService<Microsoft.Extensions.Logging.ILogger<ProfileSectionChangePublisher>>());

    /// <summary>Each client-loadable section (a route marked <see cref="WithSection"/>) and the name
    /// <c>profile.updated</c> gives it, the same first path segment a route write publishes.</summary>
    internal static IReadOnlyDictionary<ProfileSection, string> SectionRoutes(IEnumerable<EndpointDataSource> sources) {
        var routes = new Dictionary<ProfileSection, string>();
        foreach (var endpoint in sources.SelectMany(d => d.Endpoints).OfType<RouteEndpoint>()) {
            if (endpoint.Metadata.GetMetadata<ProfileSection>() is { } section
                    && SectionOf(endpoint.RoutePattern.RawText ?? string.Empty) is { } route
                    && !routes.TryAdd(section, route) && routes[section] != route) {
                // One section, one profile.updated name: a client reloads the section by that name.
                throw new InvalidOperationException(
                    $"Profile section {section.Name} is mapped under both '{routes[section]}' and '{route}'.");
            }
        }
        return routes;
    }

    /// <summary>Marks a route as one profile section: its GET and PUT answer an <c>ETag</c> of the stored
    /// section, and its PUT refuses a missing <c>If-Match</c> and one naming another copy
    /// (<see cref="CheckSectionVersion"/>).</summary>
    internal static TBuilder WithSection<TBuilder>(this TBuilder builder, ProfileSection section)
        where TBuilder : IEndpointConventionBuilder {
        builder.WithMetadata(section);
        // The PUT's 412 and 428 are declared here, with the section, so a route cannot carry one without the other.
        builder.Add(b => {
            if (b.Metadata.OfType<IHttpMethodMetadata>().Any(m => m.HttpMethods.Contains("PUT"))) {
                b.Metadata.Add(new ProducesResponseTypeMetadata(
                    StatusCodes.Status412PreconditionFailed, typeof(Microsoft.AspNetCore.Mvc.ProblemDetails), ["application/problem+json"]));
                b.Metadata.Add(new ProducesResponseTypeMetadata(
                    StatusCodes.Status428PreconditionRequired, typeof(Microsoft.AspNetCore.Mvc.ProblemDetails), ["application/problem+json"]));
            }
        });
        return builder;
    }

    /// <summary>Strong ETag: SHA-256 of the stored section's JSON (AOT-safe, through the source-generated
    /// context). Equal content gives an equal tag, whoever wrote it.</summary>
    internal static string SectionETag(ProfileSection section, IProfileStore store) =>
        "\"" + Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(
            System.Text.Json.JsonSerializer.Serialize(section.Read(store), section.DtoType, AraJsonSerializerContext.Default)))) + "\"";

    /// <summary>ADR 0015 — before a section PUT: no <c>If-Match</c> (or an empty one) is a 428, and one other
    /// than <c>*</c> that is not the stored section's tag is a 412; either way nothing runs (no store write, no
    /// <c>profile.updated</c>). Only a PUT is checked, so a POST that writes the section by a route of its own
    /// (the safety first-flip re-arm and confirm) takes no <c>If-Match</c>. After a 2xx the response carries
    /// the stored section's tag.</summary>
    internal static async ValueTask<object?> CheckSectionVersion(EndpointFilterInvocationContext ctx, EndpointFilterDelegate next) {
        var http = ctx.HttpContext;
        if (http.GetEndpoint()?.Metadata.GetMetadata<ProfileSection>() is not { } section) {
            return await next(ctx);
        }
        var store = http.RequestServices.GetRequiredService<IProfileStore>();
        if (HttpMethods.IsPut(http.Request.Method)) {
            var sent = http.Request.Headers.IfMatch.ToString().Trim();
            if (sent.Length == 0) {
                return Results.Problem(
                    title: "Precondition Required",
                    detail: $"A write of the {section.Name} settings must send the ETag of the copy it was made from as If-Match; reload before saving.",
                    statusCode: StatusCodes.Status428PreconditionRequired);
            }
            if (sent != "*" && sent != SectionETag(section, store)) {
                return Results.Problem(
                    detail: $"The {section.Name} settings changed since they were loaded; reload before saving.",
                    statusCode: StatusCodes.Status412PreconditionFailed);
            }
        }
        var result = await next(ctx);
        var status = (result as IStatusCodeHttpResult)?.StatusCode ?? StatusCodes.Status200OK;
        if (status is >= 200 and < 300) {
            http.Response.Headers.ETag = SectionETag(section, store);
        }
        return result;
    }

    public static IEndpointRouteBuilder MapProfileEndpoints(this IEndpointRouteBuilder app) {
        var profile = app.MapGroup("/api/v1/profile").WithTags("Profile");

        // #1644 — every successful section write tells the other devices (profile.updated { section }).
        profile.AddEndpointFilter(async (ctx, next) => {
            var ws = ctx.HttpContext.RequestServices.GetService<IWsBroadcaster>();
            return await PublishUpdatedAfterWrite(ctx.HttpContext, () => next(ctx), ws);
        });

        // ADR 0015 — one version check for every route that carries a section (WithSection).
        profile.AddEndpointFilter(CheckSectionVersion);

        profile.MapGet("/imaging-defaults", (IProfileStore store) =>
                Results.Ok(store.GetImagingDefaults()))
            .Produces<ImagingDefaultsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.ImagingDefaults)
            .WithName("GetImagingDefaults")
            .WithSummary("Get the active profile's imaging defaults.");

        profile.MapPut("/imaging-defaults", (ImagingDefaultsDto body, IProfileStore store) => {
            store.PutImagingDefaults(body);
            return Results.Ok(body);
        })
            .Accepts<ImagingDefaultsDto>("application/json")
            .Produces<ImagingDefaultsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.ImagingDefaults)
            .WithName("PutImagingDefaults")
            .WithSummary("Replace the active profile's imaging defaults.");

        profile.MapGet("/storage", (IProfileStore store) =>
                Results.Ok(store.GetStorageSettings()))
            .Produces<StorageSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Storage)
            .WithName("GetStorageSettings")
            .WithSummary("Get the active profile's storage settings.");

        profile.MapPut("/storage", PutStorageSettings)
            .Accepts<StorageSettingsDto>("application/json")
            .Produces<StorageSettingsDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .WithSection(ProfileSections.Storage)
            .WithName("PutStorageSettings")
            .WithSummary("Replace the active profile's storage settings.");

        profile.MapGet("/notifications", (IProfileStore store) =>
                Results.Ok(store.GetNotificationsSettings()))
            .Produces<NotificationsSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Notifications)
            .WithName("GetNotificationsSettings")
            .WithSummary("Get the active profile's notifications settings.");

        profile.MapPut("/notifications", (NotificationsSettingsDto body, IProfileStore store) => {
            store.PutNotificationsSettings(body);
            return Results.Ok(body);
        })
            .Accepts<NotificationsSettingsDto>("application/json")
            .Produces<NotificationsSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Notifications)
            .WithName("PutNotificationsSettings")
            .WithSummary("Replace the active profile's notifications settings.");

        profile.MapGet("/site", (IProfileStore store) =>
                Results.Ok(store.GetSiteSettings()))
            .Produces<SiteSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Site)
            .WithName("GetSiteSettings")
            .WithSummary("Get the active profile's site preferences.");

        profile.MapPut("/site", (SiteSettingsDto body, IProfileStore store) => {
            store.PutSiteSettings(body);
            return Results.Ok(body);
        })
            .Accepts<SiteSettingsDto>("application/json")
            .Produces<SiteSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Site)
            .WithName("PutSiteSettings")
            .WithSummary("Replace the active profile's site preferences.");

        profile.MapGet("/custom-horizon", (IProfileStore store) =>
                Results.Ok(store.GetCustomHorizon()))
            .Produces<CustomHorizonDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.CustomHorizon)
            .WithName("GetCustomHorizon")
            .WithSummary("Get the active profile's custom terrain horizon (empty points = none entered).");

        profile.MapPut("/custom-horizon", (CustomHorizonDto body, IProfileStore store) => {
            var (normalized, error) = CustomHorizonValidator.Normalize(body);
            if (error is not null) {
                return Results.Problem(
                    type: "https://openastro.net/errors/validation",
                    title: "Invalid custom horizon",
                    statusCode: StatusCodes.Status422UnprocessableEntity,
                    detail: error);
            }
            store.PutCustomHorizon(normalized!);
            return Results.Ok(normalized);
        })
            .Accepts<CustomHorizonDto>("application/json")
            .Produces<CustomHorizonDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithSection(ProfileSections.CustomHorizon)
            .WithName("PutCustomHorizon")
            .WithSummary("Replace the active profile's custom terrain horizon (points are sorted by azimuth; azimuth 0-360, altitude -10..90, max 361 points).");

        // §30.7.4 (e-4b-2) — read-only: the calibration builds stamp this server-side (daemon-owned
        // derived data, like focus-calibration), so there is deliberately no PUT.
        profile.MapGet("/calibration-state", (IProfileStore store) =>
                Results.Ok(store.GetCalibrationState()))
            .Produces<CalibrationStateDto>(StatusCodes.Status200OK)
            .WithName("GetCalibrationState")
            .WithSummary("Get the active profile's calibration-state block (guider dark library / defect map validity + last-built timestamps).");

        // #1267 item 5 — the recent and saved targets: client-authored, replaced as a whole list.
        profile.MapGet("/saved-targets", (IProfileStore store) =>
                Results.Ok(store.GetSavedTargets()))
            .Produces<SavedTargetsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.SavedTargets)
            .WithName("GetSavedTargets")
            .WithSummary("Get the active profile's recent and saved targets (name, aliases, J2000 position, source), newest first.");

        profile.MapPut("/saved-targets", (SavedTargetsDto body, IProfileStore store) => {
            var (normalized, error) = SavedTargetsValidator.Normalize(body);
            if (error is not null) {
                return Results.Problem(
                    type: "https://openastro.net/errors/validation",
                    title: "Invalid saved targets",
                    statusCode: StatusCodes.Status422UnprocessableEntity,
                    detail: error);
            }
            store.PutSavedTargets(normalized!);
            return Results.Ok(normalized);
        })
            .Accepts<SavedTargetsDto>("application/json")
            .Produces<SavedTargetsDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithSection(ProfileSections.SavedTargets)
            .WithName("PutSavedTargets")
            .WithSummary("Replace the active profile's recent and saved targets (newest first; one entry per name; at most 200; finite J2000 positions).");

        // #1362 — read-only: the connect-time reconcile records each gear slot's last-seen Alpaca identity.
        profile.MapGet("/equipment-identity", (IProfileStore store) =>
                Results.Ok(store.GetEquipmentIdentity()))
            .Produces<EquipmentIdentityDto>(StatusCodes.Status200OK)
            .WithName("GetEquipmentIdentity")
            .WithSummary("Get the active profile's last-seen Alpaca identity (UniqueID, name, seen time) per gear slot.");

        profile.MapGet("/filenames", (IProfileStore store) =>
                Results.Ok(store.GetFilenamesSettings()))
            .Produces<FilenamesSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Filenames)
            .WithName("GetFilenamesSettings")
            .WithSummary("Get the active profile's filenames settings.");

        profile.MapPut("/filenames", (FilenamesSettingsDto body, IProfileStore store) => {
            store.PutFilenamesSettings(body);
            return Results.Ok(body);
        })
            .Accepts<FilenamesSettingsDto>("application/json")
            .Produces<FilenamesSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Filenames)
            .WithName("PutFilenamesSettings")
            .WithSummary("Replace the active profile's filenames settings.");

        profile.MapGet("/safety", (IProfileStore store) =>
                Results.Ok(store.GetSafetyPolicies()))
            .Produces<SafetyPoliciesDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.SafetyPolicies)
            .WithName("GetSafetyPolicies")
            .WithSummary("Get the active profile's safety policies.");

        profile.MapPut("/safety", (SafetyPoliciesDto body, IProfileStore store) => {
            // #1589 — a clearance limit the guard cannot use: at or past 90° it never trips, at or under 0° it
            // refuses every GoTo. Refused whether or not the limit is on, so turning it on later cannot pick it up.
            if (ClearanceLimitRangeError(body) is { } clearanceError) {
                return Results.Problem(detail: clearanceError, statusCode: StatusCodes.Status400BadRequest);
            }
            // #1589 — "Stop before meridian" is one of 5, 10, 15, 20 or 30 minutes. The load-time heal snaps a
            // stored value onto that list, so a client always loads one this check accepts.
            if (MeridianPauseRangeError(body) is { } pauseError) {
                return Results.Problem(detail: pauseError, statusCode: StatusCodes.Status400BadRequest);
            }
            // §58.8 — FirstFlipConfirmed and the completed-flip record are DAEMON-owned, not
            // client-editable: the flip executor records a completed flip out-of-band and the
            // user confirms it through the dedicated endpoint, so a client Save PUTting back a
            // stale hydrate must never clobber either, nor invent a completed flip to confirm.
            // The stored values always win; confirming and re-arming go through the dedicated
            // endpoints below.
            // Atomic read-merge-write under the store lock: a Get→Put pair from here could
            // lose a concurrent completed-flip record, confirm or re-arm to a stale snapshot — the exact
            // lost-update class this merge exists to close.
            var merged = store.UpdateSafetyPolicies(current => PreserveDaemonOwnedSafetyFields(body, current));
            return Results.Ok(merged);
        })
            .Accepts<SafetyPoliciesDto>("application/json")
            .Produces<SafetyPoliciesDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .WithSection(ProfileSections.SafetyPolicies)
            .WithName("PutSafetyPolicies")
            .WithSummary("Replace the active profile's safety policies. first_flip_confirmed, " +
                "first_flip_completed_utc and first_flip_pier_side_changed are daemon-owned and ignored " +
                "on PUT (the stored values are preserved and echoed) — use POST /safety/first-flip/confirm " +
                "and POST /safety/first-flip/rearm.");

        // §58.8 — the re-arm: clears first_flip_confirmed and the completed-flip record so the NEXT
        // flip announces again and the user watches one again (after re-balancing or a rig change
        // the optics-based auto-reset can't see).
        profile.MapPost("/safety/first-flip/rearm", (IProfileStore store) =>
            Results.Ok(store.UpdateSafetyPolicies(ProfileSections.WithoutFirstFlip)))
            .Produces<SafetyPoliciesDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.SafetyPolicies) // #1807 — answers the safety tag, as a PUT does
            .WithName("RearmFirstFlipAnnounce")
            .WithSummary("Re-arm the §58.8 unconfirmed-flip announce (clears first_flip_confirmed and the " +
                "completed-flip record). Returns the updated safety policies.");

        // §58.8 (#1589) — the user's confirm: only after a flip ran to the end on this profile (the
        // executor's record), never on its own. Confirming twice writes nothing.
        profile.MapPost("/safety/first-flip/confirm", (IProfileStore store) => {
            var confirmed = store.UpdateSafetyPolicies(current =>
                ConfirmedFirstFlip(current) ?? throw new RefusalException(RefusalCatalog.FirstFlipNotCompleted,
                    "No meridian flip has completed on this profile since the last re-arm or optics change; " +
                    "watch one flip from start to end, then confirm it."));
            return Results.Ok(confirmed);
        })
            .Produces<SafetyPoliciesDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithSection(ProfileSections.SafetyPolicies)
            .WithName("ConfirmFirstFlip")
            .WithSummary("#1589 Confirm the active profile's completed meridian flip (sets first_flip_confirmed; " +
                "later flips run without the §58.8 announce). Refused with first-flip-not-completed when no " +
                "completed flip is on record. Returns the updated safety policies.");

        profile.MapGet("/autofocus", (IProfileStore store) =>
                Results.Ok(store.GetAutofocusSettings()))
            .Produces<AutofocusSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Autofocus)
            .WithName("GetAutofocusSettings")
            .WithSummary("Get the active profile's autofocus settings.");

        profile.MapPut("/autofocus", (AutofocusSettingsDto body, IProfileStore store) => {
            store.PutAutofocusSettings(body);
            return Results.Ok(body);
        })
            .Accepts<AutofocusSettingsDto>("application/json")
            .Produces<AutofocusSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Autofocus)
            .WithName("PutAutofocusSettings")
            .WithSummary("Replace the active profile's autofocus settings.");

        // One view of the knobs: what the daemon will use, not what an older build stored.
        profile.MapGet("/polar-align", GetPolarAlignSettings)
            .Produces<PolarAlignSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.PolarAlign)
            .WithName("GetPolarAlignSettings")
            .WithSummary("Get the active profile's §45 polar-alignment settings.");

        profile.MapPut("/polar-align", PutPolarAlignSettings)
            .Accepts<PolarAlignSettingsDto>("application/json")
            .Produces<PolarAlignSettingsDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .WithSection(ProfileSections.PolarAlign)
            .WithName("PutPolarAlignSettings")
            .WithSummary("Replace the active profile's §45 polar-alignment settings.");

        // #1264 — Imaging → Unguided: the probe / guard / re-centre knobs and the prior's tolerance basis.
        profile.MapGet("/unguided", (IProfileStore store) =>
                Results.Ok(store.GetUnguidedSettings()))
            .Produces<UnguidedSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Unguided)
            .WithName("GetUnguidedSettings")
            .WithSummary("Get the active profile's unguided-imaging settings.");

        profile.MapPut("/unguided", PutUnguidedSettings)
            .Accepts<UnguidedSettingsDto>("application/json")
            .Produces<UnguidedSettingsDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .WithSection(ProfileSections.Unguided)
            .WithName("PutUnguidedSettings")
            .WithSummary("Replace the active profile's unguided-imaging settings.");

        // #1364 — the guider's settings beyond Tune Guiding. Apply = PUT here, then
        // POST /equipment/guider/profile/push?scope=tuning (multi-star: POST /equipment/guider/multi-star/apply on a connected guider, else the next connect).
        profile.MapGet("/guider-advanced", (IProfileStore store) =>
                Results.Ok(store.GetGuiderAdvancedSettings()))
            .Produces<GuiderAdvancedSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.GuiderAdvanced)
            .WithName("GetGuiderAdvancedSettings")
            .WithSummary("Get the active profile's guider-advanced settings (null fields keep the guider's own).");

        profile.MapPut("/guider-advanced", (GuiderAdvancedSettingsDto body, IProfileStore store) => {
            if (GuiderAdvancedSettingsMapping.Validate(body) is { } problem) {
                return Results.Problem(detail: problem, statusCode: StatusCodes.Status400BadRequest);
            }
            var before = store.GetGuiderAdvancedSettings();
            var normalized = body with {
                RaAlgorithm = body.RaAlgorithm?.Trim(),
                DecAlgorithm = body.DecAlgorithm?.Trim(),
                DitherRaOnlySetBy = SettingSetBy.AfterSave(before.DitherRaOnly, body.DitherRaOnly, before.DitherRaOnlySetBy),
            };
            store.PutGuiderAdvancedSettings(normalized);
            // An aggressiveness still at the old algorithm's default takes the new algorithm's (PHD2's own defaults).
            store.UpdatePhd2Settings(now => GuidingDefaults.FollowAlgorithms(now, before, normalized) is var next && next != now ? next : null);
            return Results.Ok(normalized);
        })
            .Accepts<GuiderAdvancedSettingsDto>("application/json")
            .Produces<GuiderAdvancedSettingsDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .WithSection(ProfileSections.GuiderAdvanced)
            .WithName("PutGuiderAdvancedSettings")
            .WithSummary("Replace the active profile's guider-advanced settings.")
            .WithDescription("`dither_ra_only_set_by` is ignored here: the daemon keeps it. It is `ara`, `person` or null (not known), and becomes `person` when the request changes `dither_ra_only`.");

        profile.MapGet("/plate-solve", (IProfileStore store) =>
                Results.Ok(store.GetPlateSolveSettings()))
            .Produces<PlateSolveSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.PlateSolve)
            .WithName("GetPlateSolveSettings")
            .WithSummary("Get the active profile's plate-solve settings.");

        profile.MapPut("/plate-solve", PutPlateSolveSettings)
            .Accepts<PlateSolveSettingsDto>("application/json")
            .Produces<PlateSolveSettingsDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .WithSection(ProfileSections.PlateSolve)
            .WithName("PutPlateSolveSettings")
            .WithSummary("Replace the active profile's plate-solve settings.");

        profile.MapGet("/diagnostics-mode", (IProfileStore store) =>
                Results.Ok(store.GetDiagnosticsMode()))
            .Produces<DiagnosticsModeDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.DiagnosticsMode)
            .WithName("GetDiagnosticsMode")
            .WithSummary("Get the active profile's diagnostics mode.");

        profile.MapPut("/diagnostics-mode", (DiagnosticsModeDto body, IProfileStore store) => {
            store.PutDiagnosticsMode(body);
            return Results.Ok(body);
        })
            .Accepts<DiagnosticsModeDto>("application/json")
            .Produces<DiagnosticsModeDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.DiagnosticsMode)
            .WithName("PutDiagnosticsMode")
            .WithSummary("Replace the active profile's diagnostics mode.");

        // §63.19 — the read side applies the same guide-train rule as the write side, so a guide-scope
        // profile.json written before the rule never shows a rotator the daemon no longer pushes.
        profile.MapGet("/phd2", (IProfileStore store) =>
                Results.Ok(NormalizeGuideTrain(store.GetPhd2Settings())))
            .Produces<Phd2SettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Phd2)
            .WithName("GetPhd2Settings")
            .WithSummary("Get the active profile's PHD2 settings.");

        profile.MapPut("/phd2", (Phd2SettingsDto body, IProfileStore store) => {
            // §63.19 — normalize the setup type at the write boundary so an out-of-band PUT can't persist an
            // arbitrary token (#885 review): unknown → the guide_scope default, matching the client's read-side
            // coercion. Other fields keep the store's existing store-verbatim posture.
            var normalized = NormalizeGuideTrain(body);
            var rangeError = ValidateGuideExposureRange(normalized) ?? ValidateGuideCameraGain(normalized);
            if (rangeError is not null) {
                return Results.Problem(detail: rangeError, statusCode: StatusCodes.Status400BadRequest);
            }
            // New guide optics bring PHD2's minimum move for their image scale, unless the user set their own.
            var before = store.GetPhd2Settings();
            normalized = GuidingDefaults.FollowGuideOptics(before, normalized) with {
                DecGuideModeSetBy = SettingSetBy.AfterSave(before.DecGuideMode, normalized.DecGuideMode, before.DecGuideModeSetBy),
            };
            store.PutPhd2Settings(normalized);
            return Results.Ok(normalized);
        })
            .Accepts<Phd2SettingsDto>("application/json")
            .Produces<Phd2SettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Phd2)
            .WithName("PutPhd2Settings")
            .WithSummary("Replace the active profile's PHD2 settings.")
            .WithDescription("`dec_guide_mode_set_by` is ignored here: the daemon keeps it. It is `ara`, `person` or null (not known), and becomes `person` when the request changes `dec_guide_mode`.");

        profile.MapGet("/optics", (IProfileStore store) =>
                Results.Ok(store.GetOpticsSettings()))
            .Produces<OpticsSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Optics)
            .WithName("GetOpticsSettings")
            .WithSummary("Get the active profile's optics settings.");

        profile.MapPut("/optics", (OpticsSettingsDto body, IProfileStore store, HttpContext http, Microsoft.Extensions.Logging.ILogger<Program> logger) => {
            // reducer_factor multiplies focal length in the pixel-scale formula, so
            // 0 (or negative) would divide-by-zero / invert the FOV. It must stay
            // strictly positive (1.0 = no reducer/barlow).
            if (body.ReducerFactor <= 0) {
                return Results.Problem(
                    detail: "reducer_factor must be > 0 (1.0 = no reducer/barlow).",
                    statusCode: StatusCodes.Status400BadRequest);
            }
            // The remaining geometry fields use 0 = "unset"; negatives are
            // meaningless (and produce garbage FOV math) — reject rather than store.
            if (body.FocalLengthMm < 0 || body.PixelSizeUm < 0 ||
                body.SensorWidthPx < 0 || body.SensorHeightPx < 0 || body.ApertureMm < 0) {
                return Results.Problem(
                    detail: "focal_length_mm, pixel_size_um, aperture_mm and sensor dimensions must be >= 0 (0 = unset).",
                    statusCode: StatusCodes.Status400BadRequest);
            }
            LogOpticsChange(store.GetOpticsSettings(), body, http, logger);
            store.PutOpticsSettings(body);
            return Results.Ok(body);
        })
            .Accepts<OpticsSettingsDto>("application/json")
            .Produces<OpticsSettingsDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .WithSection(ProfileSections.Optics)
            .WithName("PutOpticsSettings")
            .WithSummary("Replace the active profile's optics settings.");

        // NEXTGEN §4 camera electronics — exposure-planning inputs (read noise,
        // full well, e⁻/ADU, gain, QE peak). ASCOM-sourced fields auto-capture on
        // camera connect; this pair is the manual read/override path.
        profile.MapGet("/camera-electronics", (IProfileStore store) =>
                Results.Ok(store.GetCameraElectronics()))
            .Produces<CameraElectronicsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.CameraElectronics)
            .WithName("GetCameraElectronics")
            .WithSummary("Get the active profile's camera electronics (exposure-planning inputs).");

        profile.MapPut("/camera-electronics", (CameraElectronicsDto body, IProfileStore store) => {
            // 0 = unset for the physical values; negatives are meaningless. Gain uses
            // -1 = unset (0 is a real gain on many cameras). QE peak is a fraction.
            if (!(double.IsFinite(body.ReadNoiseE) && body.ReadNoiseE >= 0) ||
                !(double.IsFinite(body.FullWellE) && body.FullWellE >= 0) ||
                !(double.IsFinite(body.ElectronsPerAdu) && body.ElectronsPerAdu >= 0)) {
                return Results.Problem(
                    detail: "read_noise_e, full_well_e and electrons_per_adu must be finite and >= 0 (0 = unset).",
                    statusCode: StatusCodes.Status400BadRequest);
            }
            if (body.Gain < -1) {
                return Results.Problem(
                    detail: "gain must be >= -1 (-1 = unset).",
                    statusCode: StatusCodes.Status400BadRequest);
            }
            if (!(double.IsFinite(body.QuantumEfficiencyPeak) &&
                  body.QuantumEfficiencyPeak is >= 0 and <= 1)) {
                return Results.Problem(
                    detail: "quantum_efficiency_peak must be in [0, 1] (0 = unset).",
                    statusCode: StatusCodes.Status400BadRequest);
            }
            store.PutCameraElectronics(body);
            return Results.Ok(body);
        })
            .Accepts<CameraElectronicsDto>("application/json")
            .Produces<CameraElectronicsDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .WithSection(ProfileSections.CameraElectronics)
            .WithName("PutCameraElectronics")
            .WithSummary("Replace the active profile's camera electronics.");

        // NEXTGEN §4 planning filter set — the user's declared filters (kind +
        // effective bandwidth), matched to sequences by name. Separate from the
        // equipment FilterInfo, which must round-trip NINA imports untouched.
        profile.MapGet("/filter-set", (IProfileStore store) =>
                Results.Ok(store.GetFilterSet()))
            .Produces<FilterSetDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.FilterSet)
            .WithName("GetFilterSet")
            .WithSummary("Get the active profile's planning filter set.");

        profile.MapPut("/filter-set", (FilterSetDto body, IProfileStore store) => {
            if ((System.Collections.Generic.IReadOnlyList<PlanningFilterDto>?)body.Filters is null) {
                return Results.Problem(
                    detail: "filters must be a list (may be empty).",
                    statusCode: StatusCodes.Status400BadRequest);
            }
            var seen = new System.Collections.Generic.HashSet<string>(System.StringComparer.OrdinalIgnoreCase);
            foreach (var f in body.Filters) {
                if (string.IsNullOrWhiteSpace(f.Name)) {
                    return Results.Problem(
                        detail: "every filter needs a non-empty name (it's the key sequences match on).",
                        statusCode: StatusCodes.Status400BadRequest);
                }
                if (!seen.Add(f.Name.Trim())) {
                    return Results.Problem(
                        detail: $"duplicate filter name '{f.Name.Trim()}' (names are case-insensitive keys).",
                        statusCode: StatusCodes.Status400BadRequest);
                }
                if (!(double.IsFinite(f.BandwidthNm) && f.BandwidthNm >= 0)) {
                    return Results.Problem(
                        detail: "bandwidth_nm must be finite and >= 0 (0 = use the kind's default).",
                        statusCode: StatusCodes.Status400BadRequest);
                }
            }
            store.PutFilterSet(body);
            return Results.Ok(body);
        })
            .Accepts<FilterSetDto>("application/json")
            .Produces<FilterSetDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .WithSection(ProfileSections.FilterSet)
            .WithName("PutFilterSet")
            .WithSummary("Replace the active profile's planning filter set.");

        // §37.4/§46.2 filter-wheel slot labels — the offline-authoring names the §38
        // editor's filter picker sources (12h.2b round-trip). Mirrored from the
        // connected wheel's Alpaca names on connect (FilterWheelService.MirrorSlotLabels);
        // distinct from the planning filter set above.
        profile.MapGet("/filter-wheel/labels", (IProfileStore store) =>
                Results.Ok(store.GetFilterWheelLabels()))
            .Produces<FilterWheelLabelsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.FilterWheelLabels)
            .WithName("GetFilterWheelLabels")
            .WithSummary("Get the active profile's filter-wheel slot labels.");

        profile.MapPut("/filter-wheel/labels", (FilterWheelLabelsDto body, IProfileStore store) => {
            if ((System.Collections.Generic.IReadOnlyList<string>?)body.Labels is null) {
                return Results.Problem(
                    detail: "labels must be a list of slot names (empty string = unused slot).",
                    statusCode: StatusCodes.Status400BadRequest);
            }
            if (body.Labels.Count is < 1 or > 32) {
                return Results.Problem(
                    detail: "labels must carry between 1 and 32 slots.",
                    statusCode: StatusCodes.Status400BadRequest);
            }
            var trimmed = new List<string>(body.Labels.Count);
            foreach (var label in body.Labels) {
                var t = (label ?? string.Empty).Trim();
                if (t.Length > 64) {
                    return Results.Problem(
                        detail: "a slot label can be at most 64 characters.",
                        statusCode: StatusCodes.Status400BadRequest);
                }
                trimmed.Add(t);
            }
            var normalized = new FilterWheelLabelsDto(trimmed);
            store.PutFilterWheelLabels(normalized);
            return Results.Ok(normalized);
        })
            .Accepts<FilterWheelLabelsDto>("application/json")
            .Produces<FilterWheelLabelsDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .WithSection(ProfileSections.FilterWheelLabels)
            .WithName("PutFilterWheelLabels")
            .WithSummary("Replace the active profile's filter-wheel slot labels.");

        // #1075 — filter-wheel policy: whether the daemon parks the wheel on slot 0 the first
        // time it connects after the daemon starts (#1066). Whole-section PUT like the others.
        profile.MapGet("/filter-wheel/policy", (IProfileStore store) =>
                Results.Ok(store.GetFilterWheelPolicy()))
            .Produces<FilterWheelPolicyDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.FilterWheelPolicy)
            .WithName("GetFilterWheelPolicy")
            .WithSummary("Get the active profile's filter-wheel policy (home on first connect).");

        profile.MapPut("/filter-wheel/policy", (FilterWheelPolicyDto body, IProfileStore store) => {
            store.PutFilterWheelPolicy(body);
            return Results.Ok(body);
        })
            .Accepts<FilterWheelPolicyDto>("application/json")
            .Produces<FilterWheelPolicyDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.FilterWheelPolicy)
            .WithName("PutFilterWheelPolicy")
            .WithSummary("Replace the active profile's filter-wheel policy.");

        // #1700 — which switch port is the camera's cooling fan (both fields null = none).
        profile.MapGet("/cooling-fan", (IProfileStore store) =>
                Results.Ok(store.GetCoolingFan()))
            .Produces<CoolingFanDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.CoolingFan)
            .WithName("GetCoolingFan")
            .WithSummary("Get the switch port designated as the active profile's cooling fan.");

        profile.MapPut("/cooling-fan", (CoolingFanDto body, IProfileStore store) => {
            if (CoolingFanInterlock.DesignationError(body) is { } error) {
                return Results.Problem(
                    type: "https://openastro.net/errors/validation",
                    title: "Invalid cooling fan",
                    statusCode: StatusCodes.Status422UnprocessableEntity,
                    detail: error);
            }
            store.PutCoolingFan(body);
            return Results.Ok(body);
        })
            .Accepts<CoolingFanDto>("application/json")
            .Produces<CoolingFanDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithSection(ProfileSections.CoolingFan)
            .WithName("PutCoolingFan")
            .WithSummary("Designate the active profile's cooling fan: a switch's device_id and port_id, or both null for none.");

        // #1689 — the dome's geometry, tolerance and follow-the-mount setting.
        profile.MapGet("/dome", (IProfileStore store) =>
                Results.Ok(store.GetDomeSettings()))
            .Produces<DomeSettingsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.Dome)
            .WithName("GetDomeSettings")
            .WithSummary("Get the active profile's dome geometry and follow-the-mount setting.");

        profile.MapPut("/dome", PutDomeSettings)
            .Accepts<DomeSettingsDto>("application/json")
            .Produces<DomeSettingsDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .WithSection(ProfileSections.Dome)
            .WithName("PutDomeSettings")
            .WithSummary("Replace the active profile's dome geometry and tolerances (follow_mount is kept; POST /equipment/dome/follow changes it); a scope outside the dome radius is refused with a reason.");

        // The slew settle, the rotator limits and the AlpacaBridge address (every field optional).
        profile.MapGet("/rig-setup", (IProfileStore store) =>
                Results.Ok(store.GetRigSetup()))
            .Produces<RigSetupDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.RigSetup)
            .WithName("GetRigSetup")
            .WithSummary("Get the active profile's slew settle time, rotator limits and AlpacaBridge address (null = not set).");

        profile.MapPut("/rig-setup", PutRigSetup)
            .Accepts<RigSetupDto>("application/json")
            .Produces<RigSetupDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .WithSection(ProfileSections.RigSetup)
            .WithName("PutRigSetup")
            .WithSummary("Replace the active profile's slew settle time, rotator limits and AlpacaBridge address; a field left out or null is cleared.");

        profile.MapGet("/equipment-connection", (IProfileStore store) =>
                Results.Ok(store.GetEquipmentConnection()))
            .Produces<EquipmentConnectionDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.EquipmentConnection)
            .WithName("GetEquipmentConnection")
            .WithSummary("Get the active profile's equipment auto-connect bools.");

        profile.MapPut("/equipment-connection", (EquipmentConnectionDto body, IProfileStore store) => {
            store.PutEquipmentConnection(body);
            return Results.Ok(body);
        })
            .Accepts<EquipmentConnectionDto>("application/json")
            .Produces<EquipmentConnectionDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.EquipmentConnection)
            .WithName("PutEquipmentConnection")
            .WithSummary("Replace the active profile's equipment auto-connect bools.");

        // §65.2 stretch defaults — controls the §40.5 frame-viewer's
        // default palette for Light frames + manual-slider seed values.
        // Calibration frames (Dark/Bias/Flat) always render linear and
        // ignore this setting per §65.2.
        profile.MapGet("/stretch-defaults", (IProfileStore store) =>
                Results.Ok(store.GetStretchDefaults()))
            .Produces<StretchDefaultsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.StretchDefaults)
            .WithName("GetStretchDefaults")
            .WithSummary("Get the active profile's stretch defaults (§65.2).");

        profile.MapPut("/stretch-defaults", (StretchDefaultsDto body, IProfileStore store) => {
            store.PutStretchDefaults(body);
            return Results.Ok(body);
        })
            .Accepts<StretchDefaultsDto>("application/json")
            .Produces<StretchDefaultsDto>(StatusCodes.Status200OK)
            .WithSection(ProfileSections.StretchDefaults)
            .WithName("PutStretchDefaults")
            .WithSummary("Replace the active profile's stretch defaults.");

        return app;
    }

    /// <summary>§58.8 — the safety-policies PUT merge: daemon-owned fields keep their STORED
    /// value regardless of what the client sent: <c>FirstFlipConfirmed</c> and the completed-flip
    /// record (#1589; the executor records a completed flip out-of-band and the user confirms it
    /// through its own endpoint — a stale panel hydrate PUT back later must neither clobber them
    /// nor invent a flip to confirm). Extracted so the ownership rule is unit-testable without a
    /// web host.</summary>
    internal static SafetyPoliciesDto PreserveDaemonOwnedSafetyFields(
        SafetyPoliciesDto incoming, SafetyPoliciesDto stored) =>
        incoming with {
            FirstFlipConfirmed = stored.FirstFlipConfirmed,
            FirstFlipCompletedUtc = stored.FirstFlipCompletedUtc,
            FirstFlipPierSideChanged = stored.FirstFlipPierSideChanged,
        };

    /// <summary>#1589 — the PUT check of the clearance limit: null when <c>clearance_max_altitude_deg</c> is a
    /// usable altitude (above 0° and under 90°), else the 400 detail. Extracted for unit tests.</summary>
    internal static string? ClearanceLimitRangeError(SafetyPoliciesDto body) {
        ArgumentNullException.ThrowIfNull(body);
        var limit = body.ClearanceMaxAltitudeDeg;
        return double.IsFinite(limit) && limit > 0 && limit < 90
            ? null
            : string.Create(System.Globalization.CultureInfo.InvariantCulture,
                $"clearance_max_altitude_deg must be above 0 and under 90 degrees (got {limit}).");
    }

    /// <summary>#1589 — the PUT check of "Stop before meridian": null when <c>meridian_pause_min</c> is one of
    /// <see cref="MeridianPause.Choices"/>, else the 400 detail. Extracted for unit tests.</summary>
    internal static string? MeridianPauseRangeError(SafetyPoliciesDto body) {
        ArgumentNullException.ThrowIfNull(body);
        return MeridianPause.IsAllowed(body.MeridianPauseMin)
            ? null
            : string.Create(System.Globalization.CultureInfo.InvariantCulture,
                $"meridian_pause_min must be one of {string.Join(", ", MeridianPause.Choices)} (got {body.MeridianPauseMin}).");
    }

    /// <summary>§58.8 (#1589) — the user's confirm of a completed flip: the policies with
    /// <c>FirstFlipConfirmed</c> set and the record kept; <paramref name="current"/> itself when it
    /// is already confirmed (no write); null when no completed flip is on record (refused).</summary>
    internal static SafetyPoliciesDto? ConfirmedFirstFlip(SafetyPoliciesDto current) =>
        current.FirstFlipConfirmed ? current
        : current.FirstFlipCompletedUtc is null ? null
        : current with { FirstFlipConfirmed = true };

    /// <summary>§63.19 — write-boundary normalization for the guide setup type: only the openapi enum
    /// tokens pass through; anything else (case/whitespace variants included, matching the client's
    /// read-side coercion) becomes the <c>guide_scope</c> default. Extracted for unit tests.</summary>
    internal static string NormalizeGuiderSetupType(string? setupType) =>
        GuiderSettings.NormalizeSetupType(setupType);

    /// <summary>The guide-train rule at the write boundary: the setup type is coerced to its enum and a
    /// rotator selection only survives on an off-axis guider. PHD2 turns its calibration by every move of
    /// the rotator it is given, which is right for an OAG (the guide camera turns with it) and wrong for a
    /// separate guide scope (it doesn't) — so a guide-scope profile never stores one, and the push tells the
    /// guider "None". Extracted for unit tests.</summary>
    internal static Phd2SettingsDto NormalizeGuideTrain(Phd2SettingsDto body) {
        var setupType = GuiderSettings.NormalizeSetupType(body.GuiderSetupType);
        return body with {
            GuiderSetupType = setupType,
            GuiderRotator = GuiderSettings.UsesGuideCameraRotator(setupType) ? body.GuiderRotator : string.Empty,
        };
    }

    /// <summary>#1689 — <c>PUT /profile/dome</c>. <c>follow_mount</c> is only changed by
    /// <c>POST /equipment/dome/follow</c> (it checks the dome first), so the stored value is kept: a client
    /// saving geometry with a stale copy must not turn following back on, or off.</summary>
    internal static IResult PutDomeSettings(DomeSettingsDto body, IProfileStore store) {
        body = body with { FollowMount = store.GetDomeSettings().FollowMount };
        if (DomeSettingsValidator.Error(body) is { } error) {
            return Results.Problem(
                type: "https://openastro.net/errors/validation",
                title: "Invalid dome settings",
                statusCode: StatusCodes.Status422UnprocessableEntity,
                detail: error);
        }
        store.PutDomeSettings(body);
        return Results.Ok(body);
    }

    /// <summary><c>PUT /profile/rig-setup</c>: a value the rig could not obey is a 400 and never reaches the store. The
    /// answer is what was stored (the address trimmed, a blank one cleared).</summary>
    internal static IResult PutRigSetup(RigSetupDto body, IProfileStore store) {
        body = RigSetupValidator.Tidy(body);
        if (RigSetupValidator.Error(body) is { } error) {
            return Results.Problem(detail: error, statusCode: StatusCodes.Status400BadRequest);
        }
        store.PutRigSetup(body);
        return Results.Ok(body);
    }

    /// <summary>#1589 — the PUT check of the wait between plate-solve tries: null when <c>retry_delay_sec</c> is
    /// absent or 0 to <see cref="ProfileSections.MaxRetryDelaySec"/>, else the 400 detail. Extracted for unit
    /// tests.</summary>
    internal static string? RetryDelayRangeError(PlateSolveSettingsDto body) {
        ArgumentNullException.ThrowIfNull(body);
        return body.RetryDelaySec is null or (>= 0 and <= ProfileSections.MaxRetryDelaySec)
            ? null
            : string.Create(System.Globalization.CultureInfo.InvariantCulture,
                $"retry_delay_sec must be 0 to {ProfileSections.MaxRetryDelaySec} (got {body.RetryDelaySec}).");
    }

    /// <summary>#1215 — <c>PUT /profile/plate-solve</c> echoes what the store HOLDS, not the body as
    /// typed: the normalizer's stock-solver-path → bundled <c>astap_cli</c> migration runs on the
    /// write path, and a client that adopts the echo (the settings panels do) kept showing the typed
    /// path. Extracted so the echo rule is unit-testable with a real store.</summary>
    internal static IResult PutPlateSolveSettings(PlateSolveSettingsDto body, IProfileStore store) {
        if (RetryDelayRangeError(body) is { } delayError) {
            return Results.Problem(detail: delayError, statusCode: StatusCodes.Status400BadRequest);
        }
        // #1589 — an app older than retry_delay_sec sends no such key: keep the stored wait, never reset it to 0.
        if (body.RetryDelaySec is null) {
            body = body with { RetryDelaySec = store.GetPlateSolveSettings().RetryDelaySec ?? 0 };
        }
        store.PutPlateSolveSettings(body);
        return Results.Ok(store.GetPlateSolveSettings());
    }

    /// <summary>§29 / §43-2b / §42.5 — <c>PUT /profile/storage</c> write-boundary validation: an invalid
    /// disk-space pair or a negative retention value is a 400 and never reaches the store. Extracted so
    /// the 400s are unit-testable without a host (#1145).</summary>
    internal static IResult PutStorageSettings(StorageSettingsDto body, IProfileStore store) {
        // §29 — reject an invalid disk-space threshold pair at write so the stored profile always matches
        // what the monitor enforces (no silent fallback to defaults while the UI shows the bad numbers).
        if (body.MinFreeDiskCriticalGb < 1 || body.MinFreeDiskWarnGb <= body.MinFreeDiskCriticalGb) {
            return Results.Problem(
                detail: "min_free_disk_critical_gb must be >= 1 and strictly below min_free_disk_warn_gb.",
                statusCode: StatusCodes.Status400BadRequest);
        }
        // §43-2b retention — 0 means keep everything; negative is meaningless, reject at write so the
        // stored profile always matches what the pruner enforces.
        if (body.BackupRetentionCount < 0) {
            return Results.Problem(
                detail: "backup_retention_count must be >= 0 (0 keeps every snapshot).",
                statusCode: StatusCodes.Status400BadRequest);
        }
        // §42.5 fault-log retention — same contract: 0 keeps everything, negative is rejected (#1145).
        if (body.FaultLogRetentionDays < 0) {
            return Results.Problem(
                detail: "fault_log_retention_days must be >= 0 (0 keeps every fault row).",
                statusCode: StatusCodes.Status400BadRequest);
        }
        // #1148 — legacy tokens (fits_rice/fits_gzip, rice/gzip) are accepted and stored as their
        // current meaning; the echo carries what was stored so the client adopts it.
        body = StorageFormatTokens.Normalize(body);
        store.PutStorageSettings(body);
        return Results.Ok(body);
    }

    /// <summary>#1264 — write-boundary validation: the guard's two eccentricity bars must be ordered and
    /// in (0, 1], its counts positive, the ladder ascending and positive, the re-centre figures positive,
    /// and the tolerance basis one of the three names — a bad body would hand the sequencer a guard that
    /// never steps or a probe that never passes.</summary>
    internal static IResult PutUnguidedSettings(UnguidedSettingsDto body, IProfileStore store) {
        static IResult Bad(string detail) => Results.Problem(detail: detail, statusCode: StatusCodes.Status400BadRequest);
        if (!(double.IsFinite(body.EccentricityTolerance) && body.EccentricityTolerance > 0 && body.EccentricityTolerance <= 1)) {
            return Bad("eccentricity_tolerance must be in (0, 1]");
        }
        if (!(double.IsFinite(body.GoodEccentricity) && body.GoodEccentricity > 0 && body.GoodEccentricity < body.EccentricityTolerance)) {
            return Bad("good_eccentricity must be in (0, eccentricity_tolerance)");
        }
        if (body.StepDownAfter < 1 || body.StepUpAfter < 1) {
            return Bad("step_down_after and step_up_after must be at least 1");
        }
        if (body.ProbeRungsSeconds is { Count: > 0 } rungs) {
            if (rungs.Count > 10 || rungs.Any(r => !double.IsFinite(r) || r <= 0)) {
                return Bad("probe_rungs_seconds must hold 1–10 positive exposures");
            }
            for (var i = 1; i < rungs.Count; i++) {
                if (rungs[i] <= rungs[i - 1]) {
                    return Bad("probe_rungs_seconds must be strictly ascending");
                }
            }
        }
        if (!(double.IsFinite(body.RecentreDriftArcmin) && body.RecentreDriftArcmin > 0) || body.RecentreSolveEveryN < 1) {
            return Bad("recentre_drift_arcmin must be positive and recentre_solve_every_n at least 1");
        }
        if (!UnguidedPriorToleranceBases.IsValid(body.PriorToleranceBasis)) {
            return Bad("prior_tolerance_basis must be \"max\", \"pixel\" or \"seeing\"");
        }
        store.PutUnguidedSettings(body);
        return Results.Ok(body);
    }

    /// <summary>§45.12 — <c>PUT /profile/polar-align</c>. The live loop re-reads these settings before
    /// every frame, so a bad exposure or an unknown loop mode must be refused at the write boundary
    /// (400) rather than reaching the camera. Extracted so the 400s are unit-testable without a host.</summary>
    /// <summary>§45.12 — what the daemon will use, not what an older build stored: the turn and
    /// main-camera exposure knobs come back clamped (PolarAlignSettingsClamp), as every read in the service
    /// applies them.</summary>
    internal static IResult GetPolarAlignSettings(IProfileStore store) =>
        Results.Ok(PolarAlignSettingsClamp.Apply(store.GetPolarAlignSettings()));

    internal static IResult PutPolarAlignSettings(PolarAlignSettingsDto body, IProfileStore store) {
        if (!(double.IsFinite(body.ExposureSeconds) && body.ExposureSeconds > 0 && body.ExposureSeconds <= 60)) {
            return Results.Problem(detail: "exposure_seconds must be greater than 0 and at most 60",
                statusCode: StatusCodes.Status400BadRequest);
        }
        if (body.Binning is < PolarAlignBinning.Auto or > PolarAlignBinning.Max) {
            return Results.Problem(detail: $"binning must be 0 (auto) or 1 to {PolarAlignBinning.Max}",
                statusCode: StatusCodes.Status400BadRequest);
        }
        if (body.LoopMode is not (PolarAlignLoopModes.Loop or PolarAlignLoopModes.SingleFrame)) {
            return Results.Problem(detail: "loop_mode must be \"loop\" or \"single\"",
                statusCode: StatusCodes.Status400BadRequest);
        }
        // #2082 — a camera the routine cannot pick: refused like an unknown loop mode (a typo must not become the guide
        // camera silently). An absent key is the guide camera (the record's default).
        if (!PolarAlignCameras.IsValid(body.Camera)) {
            return Results.Problem(detail: "camera must be \"guide\" or \"main\"",
                statusCode: StatusCodes.Status400BadRequest);
        }
        if (!PolarAlignStartModes.IsValid(body.StartMode)) {
            return Results.Problem(detail: "start_mode must be \"home\" or \"here\"",
                statusCode: StatusCodes.Status400BadRequest);
        }
        // The turn and main-camera exposure knobs have no control in the app yet (#1736), and an older build
        // stored any value: a stored value outside the range must not make the panel's own edits (the
        // whole DTO comes back on every PUT) fail over a field the user cannot reach. Clamp, don't refuse
        // — the same table the service applies on every read (PolarAlignSettingsClamp).
        body = PolarAlignSettingsClamp.Apply(body);
        store.PutPolarAlignSettings(body);
        return Results.Ok(body);
    }

    /// <summary>§76.2 — write-boundary validation of the guide exposure range. The range feeds BOTH
    /// the dark-library build and the guiding bounds, so an inverted or non-positive range would
    /// silently corrupt both consumers; the wizard gates it client-side, but out-of-band PUTs must
    /// not slip by. Returns the 400 detail, or null when valid. Extracted for unit tests.</summary>
    internal static string? ValidateGuideExposureRange(Phd2SettingsDto body) =>
        body.GuideExposureMinMs <= 0 || body.GuideExposureMaxMs <= 0 ||
        body.GuideExposureMinMs > body.GuideExposureMaxMs
            ? "guide_exposure_min_ms/guide_exposure_max_ms must be > 0 with min <= max."
            : body.GuideExposureMs < 0
                ? "guide_exposure_ms must be >= 0 (0 = leave the guider's own exposure)."
                : null;

    /// <summary>The guider refuses a gain outside 0..100 (percent of the camera's range).</summary>
    internal static string? ValidateGuideCameraGain(Phd2SettingsDto body) =>
        body.GuideCameraGain is < 0 or > 100 ? "guide_camera_gain must be 0..100 (percent of the camera's gain range)." : null;

    /// <summary>A pixel size that went to 0 mid-session on the rig (11-13) left no trace: an optics PUT that
    /// changes the optics names the client that sent it. An identical PUT logs nothing.</summary>
    internal static void LogOpticsChange(OpticsSettingsDto before, OpticsSettingsDto after, HttpContext http,
            Microsoft.Extensions.Logging.ILogger logger) {
        if (before == after) {
            return;
        }
        var remoteIp = http.Connection.RemoteIpAddress?.ToString() ?? "unknown";
        var userAgent = http.Request.Headers.UserAgent.ToString();
        LogOpticsReplaced(logger, remoteIp, userAgent, before, after);
    }

    [Microsoft.Extensions.Logging.LoggerMessage(EventId = 3730,
        Level = Microsoft.Extensions.Logging.LogLevel.Information,
        Message = "Optics replaced by PUT from {RemoteIp} ({UserAgent}): {Before} -> {After}")]
    private static partial void LogOpticsReplaced(Microsoft.Extensions.Logging.ILogger logger, string remoteIp,
        string userAgent, OpticsSettingsDto before, OpticsSettingsDto after);
}