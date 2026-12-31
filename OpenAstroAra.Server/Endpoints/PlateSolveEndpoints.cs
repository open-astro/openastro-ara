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
using OpenAstroAra.Core.Model;
using OpenAstroAra.Core.Utility;
using OpenAstroAra.Sequencer.SequenceItem.Guider;
using OpenAstroAra.Server.Contracts;
using OpenAstroAra.Server.Contracts.Refusals;
using OpenAstroAra.Server.Services;
using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;

namespace OpenAstroAra.Server.Endpoints;

/// <summary>
/// §18.I plate-solve endpoints. For v0.0.1 this exposes solving a catalogued frame; a live solver backend
/// (ASTAP) must be installed + its path set in the profile. The §28 centering loop (capture → solve → sync →
/// re-slew) builds on the same <see cref="IPlateSolveService"/>.
/// </summary>
public static class PlateSolveEndpoints {
    public static IEndpointRouteBuilder MapPlateSolveEndpoints(this IEndpointRouteBuilder app) {
        var solve = app.MapGroup("/api/v1/platesolve").WithTags("PlateSolve");

        solve.MapPost("/frames/{id:guid}/solve", SolveFrameAsync)
            .Produces<PlateSolveResultDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status404NotFound)
            .ProducesProblem(StatusCodes.Status422UnprocessableEntity) // solver/profile not configured
            .WithName("SolveFrame")
            .WithSummary("Plate-solve a catalogued frame and return its astrometric solution.");

        // §18.I — trigger the §28 slew-and-center loop as a §65.5 background job (minutes of
        // capture → solve → sync → re-slew iterations — far too long for a request). Returns
        // 202 + the job; poll GET /api/v1/jobs/{id} (a non-converged, mis-configured, or
        // equipment-faulted run surfaces as a Failed job with the reason in error_message) and
        // cancel via DELETE /api/v1/jobs/{id}. Single-flight is layered: the job service runs
        // one "center" job at a time (a second POST joins the running job), and
        // CenteringService's internal gate additionally serializes against the §58.4 flip
        // recenter and the §35 safety recenter.
        solve.MapPost("/center", CenterAsync)
            .Produces<BatchJobDto>(StatusCodes.Status202Accepted)
            .ProducesProblem(StatusCodes.Status400BadRequest)
            .ProducesProblem(StatusCodes.Status409Conflict) // #1149 — a centering job for another target is running; #2066 — polar-align-moving-mount while Polar Align runs
            .WithName("CenterOnCoordinates")
            .WithSummary("Slew the mount to coordinates and center by iterative plate solves, as a background job.");

        // §57.4 — "Verify Position — show me an image" after a Stop Mount: one quick snapshot, solved, beside
        // the mount's reported and intended positions. Synchronous (a 2 s exposure + one solve); 422 when the
        // solver or optics are not configured, 409 when no camera is connected to take the snapshot.
        solve.MapPost("/verify-position", VerifyPositionAsync)
            .Accepts<VerifyPositionRequestDto>("application/json")
            .Produces<VerifyPositionResultDto>(StatusCodes.Status200OK)
            .ProducesProblem(StatusCodes.Status422UnprocessableEntity)
            .ProducesProblem(StatusCodes.Status409Conflict)
            .WithName("VerifyMountPosition")
            .WithDescription("A 409 or 422 problem carries a stable `reason`, one of the `RefusalReason` values (ADR 0022). Here: `no-camera`, `camera-busy`, `gate-stuck`, `storage-unavailable`, `optics-not-set` (with `missing`), `solver-not-set` and `capture-settings-unsupported`.")
            .WithSummary("§57.4 Verify-Position: a quick snapshot plate-solved and compared with the mount's reported and intended positions.");

        // #1121 — read-only: is there a star database where the solver will look? A fresh install
        // that skipped the DEPLOY.md download fails every solve with ASTAP exit 32, and only the
        // daemon log said why. Settings → Plate solving shows this.
        solve.MapGet("/database", GetDatabaseStatus)
            .Produces<PlateSolveDatabaseStatusDto>(StatusCodes.Status200OK)
            .WithName("GetPlateSolveDatabaseStatus")
            .WithSummary("Report the ASTAP star-database directory's contents and whether the solver binary exists.");

        return app;
    }

    // Extracted (not an inline lambda) so the wiring is unit-testable with mocked services.
    // [FromBody]/[FromServices] are explicit: a host that maps this group without registering the verify
    // service (the settings-wiring test) must still infer every route's parameters.
    public static async Task<IResult> VerifyPositionAsync([Microsoft.AspNetCore.Mvc.FromBody] VerifyPositionRequestDto? request,
            [Microsoft.AspNetCore.Mvc.FromServices] IVerifyPositionService verify, CancellationToken ct) {
        // A Refusal or a fault leaves as the exception: RefusalHandler answers the first (ADR 0022), the
        // rest keep their own 5xx path.
        return Results.Ok(await verify.VerifyAsync(request?.ExposureSeconds, ct));
    }

    // Extracted (not an inline lambda) so the wiring is unit-testable with a real store.
    public static IResult GetDatabaseStatus(IProfileStore store) =>
        Results.Ok(BuildDatabaseStatus(store.GetPlateSolveSettings(), System.IO.File.Exists));

    /// <summary>The status for <paramref name="settings"/>, with the same "directory holds files"
    /// rule the solver applies before passing <c>-d</c>
    /// (<see cref="OpenAstroAra.PlateSolving.Solvers.AstapStarDatabase.EffectiveLocation"/>). Since #1136 the
    /// scan covers the Data Manager's package subdirectories too, so a database installed from Settings → Sky
    /// data is listed here exactly as a solve will find it.</summary>
    public static PlateSolveDatabaseStatusDto BuildDatabaseStatus(PlateSolveSettingsDto settings, Func<string, bool> fileExists) {
        // A blank path reads as the default directory, the same rule the solver and the Data Manager apply (#1136).
        var configured = SolverPathMigration.EffectiveIndexPath(settings.IndexDownloadPath);
        var solverPath = settings.PathOrEndpoint?.Trim() ?? string.Empty;
        var effective = OpenAstroAra.PlateSolving.Solvers.AstapStarDatabase.EffectiveLocation(configured);
        return new PlateSolveDatabaseStatusDto(
            ConfiguredPath: configured,
            EffectivePath: effective,
            FileCount: effective is null ? 0 : OpenAstroAra.PlateSolving.Solvers.AstapStarDatabase.CountFiles(effective),
            Databases: OpenAstroAra.PlateSolving.Solvers.AstapStarDatabase.Databases(effective),
            SolverPath: solverPath,
            SolverFound: SolverPathMigration.MissingSolverBinary(settings, fileExists) is null && solverPath.Length > 0);
    }

    // Extracted (not an inline lambda) so the wiring is unit-testable with mocked services.
    public static async Task<IResult> CenterAsync(CenterRequestDto? request, ICenteringService centering, IBatchJobService jobs,
            OpenAstroAra.Profile.Interfaces.IProfileService profileService,
            [Microsoft.AspNetCore.Mvc.FromServices] IMountClockGate? mountClock = null,
            [Microsoft.AspNetCore.Mvc.FromServices] ITelescopeService? telescope = null,
            [Microsoft.AspNetCore.Mvc.FromServices] IGuiderPort? guider = null, CancellationToken ct = default) {
        // Doubles reject NaN too: NaN fails every range comparison, so `is not` catches it.
        if (request is null
                || request.RaHours is not (>= 0 and < 24)
                || request.DecDegrees is not (>= -90 and <= 90)) {
            return Results.Problem("Centering needs ra_hours in [0, 24) and dec_degrees in [-90, 90].",
                statusCode: StatusCodes.Status400BadRequest);
        }
        // #2066 (ARA-2) — Polar Align holds the mount for its whole run: Center's GoTo would run beside its next turn.
        // Refused before a job is queued (the mediator's GoTo refuses it again, for a center that started first).
        MoveAdmission.ThrowIfPolarAlignMovesTheMount(null, "centering GoTo", telescope);
        var target = new OpenAstroAra.Astrometry.Coordinates(request.RaHours, request.DecDegrees,
            OpenAstroAra.Astrometry.Epoch.J2000, OpenAstroAra.Astrometry.Coordinates.RAType.Hours);
        // Job total = the profile's solve-attempt budget, read at enqueue time (the autofocus
        // pattern). Clamped to ≥1 (no active profile / zero attempts still yields a sane 0→1
        // progress bar); the job service's monotone/clamped tick keeps done in range if the
        // live loop runs a different attempt count.
        var attempts = Math.Max(1, profileService.ActiveProfile?.PlateSolveSettings?.NumberOfAttempts ?? 1);
        // #1149 — the job's identity is its target: a second POST for the SAME coordinates joins the
        // running job (the §65.5 policy); one for OTHER coordinates is a 409 naming the running job,
        // not a silent join that reports the wrong target as centred.
        var identity = CenterIdentity(request.RaHours, request.DecDegrees);
        // #2071 — the centring slews would be refused inside the job; answer the cause now instead. Checked
        // before Enqueue on purpose: while the gate is closed a repeat Center for the running job's target
        // is refused too rather than joining it, so the user sees the cause instead of a job that cannot slew.
        // Like a REST GoTo, a Center sent while a clock push is running (the app's time sync just after it
        // connects) waits for it, up to about 10 s, instead of a 409 the push is about to lift.
        if (mountClock is not null && await mountClock.MountClockRefusalAfterPushAsync(ct).ConfigureAwait(false) is { } clockRefusal) {
            throw new RefusalException(RefusalCatalog.MountClockNotVerified, clockRefusal);
        }
        // Item L — the centring GoTo would be refused inside the job, where the app could show only a sentence: the
        // Telescope service's own mount-position-unverified refusal answers now, so the app can ask "Is the mount at Home?".
        if (telescope is not null && await telescope.PositionUnverifiedRefusalAsync(ct).ConfigureAwait(false) is { } unverified) {
            throw unverified;
        }
        BatchJobDto job;
        try {
            job = jobs.Enqueue("center", totalSteps: attempts, CenterWork(centering, target, attempts, guider, telescope), identity);
        } catch (BatchJobConflictException ex) {
            // BatchJobConflictException stays (filter-offset calibration shares it); here it becomes the refusal.
            throw new RefusalException(RefusalCatalog.CenterInProgress,
                $"A centering job for another target ({ex.RunningIdentity}) is already running (job {ex.RunningJobId}); "
                    + "wait for it or cancel it (DELETE /api/v1/jobs/{id}) before centering on a different target.",
                new Dictionary<string, object?> { ["job_id"] = ex.RunningJobId.ToString() });
        }
        return Results.Accepted($"/api/v1/jobs/{job.JobId}", job);
    }

    /// <summary>The centering job's identity (#1149): its target to 1e-6 h / 1e-6°, so a repeat POST
    /// for the same target joins the running job and one for another target conflicts.</summary>
    internal static string CenterIdentity(double raHours, double decDegrees) =>
        string.Create(System.Globalization.CultureInfo.InvariantCulture, $"center:{raHours:F6}h,{decDegrees:F6}d");

    /// <summary>The job body <see cref="CenterAsync"/> enqueues: one tick per completed solve
    /// attempt, then converge-or-fail. Guiding that was on stops first and is on again after a center that worked; after any
    /// other end it stays off, as after a person's GoTo. Public so tests run the real body against a mocked
    /// centering service instead of a copy kept in lockstep.</summary>
    [System.Diagnostics.CodeAnalysis.SuppressMessage("Design", "CA1031:Do not catch general exception types",
        Justification = "The job runner only records failures from a narrow exception allow-list; anything else (solver configuration, equipment/mediator faults) would fault the worker task and strand the job in 'running', so foreign exceptions are re-thrown as InvalidOperationException with the original preserved as the inner exception.")]
    public static Func<Action<int>, CancellationToken, Task> CenterWork(ICenteringService centering,
            OpenAstroAra.Astrometry.Coordinates target, int attempts, IGuiderPort? guider = null, IMountMotionControl? mount = null) =>
        async (tick, ct) => {
            var solved = 0;
            var solveProgress = new Progress<OpenAstroAra.PlateSolving.PlateSolveProgress>(p => {
                if (p.PlateSolveResult is not null) {
                    tick(Math.Min(Interlocked.Increment(ref solved), attempts));
                }
            });
            OpenAstroAra.PlateSolving.PlateSolveResult result;
            // #2449 — the watch covers the guider's stop and start too: the centering looks for a stop of the mount only during itself.
            await using var stop = new MountStopWatch(mount, ct);
            using var held = stop.HoldGoTos();
            try {
                var stopped = guider is not null && await StopGuiding.BeforeMountMoveAsync(guider, ct) ? guider : null;
                stop.ThrowIfStopped();
                result = await centering.CenterOnTarget(target, new CenterOptions(RefocusWhenBlurred: true), solveProgress, progress: null, ct);
                if (stopped is not null && result?.Success == true) {
                    await GuideAgainAsync(stopped, stop);
                }
            } catch (OperationCanceledException) {
                throw; // a cancelled job must record "cancelled", not "failed"
            } catch (System.IO.FileNotFoundException ex) {
                // Same sanitization as SolveFrameAsync: the framework message embeds the full
                // server-side path — replace it rather than leak it into error_message.
                throw new InvalidOperationException(
                    "Plate-solver executable not found — check the solver path (e.g. ASTAPLocation) in the profile.", ex);
            } catch (Exception ex) when (ex is not InvalidOperationException) {
                throw new InvalidOperationException(ex.Message, ex);
            }
            if (result?.Success != true) {
                ct.ThrowIfCancellationRequested(); // the solver answers "not solved" when a cancel kills it
                throw new InvalidOperationException(CenterFailure(result));
            }
            tick(attempts); // settle at total; the job service's tick guard makes this final
        };

    /// <summary>Longer than a guider that works takes to say that it stopped.</summary>
    private static readonly TimeSpan GuiderStopLimit = TimeSpan.FromSeconds(3);

    /// <summary>Starts guiding after a person's Center. When the job is cancelled or the mount is stopped meanwhile, the guider is
    /// stopped again: the guider program goes on with a start that is cancelled, and its client can then even return as if it
    /// guided. The job waits for that stop for <see cref="GuiderStopLimit"/> at the most, and not at all while the guider still
    /// looks for its star.</summary>
    private static async Task GuideAgainAsync(IGuiderPort guider, MountStopWatch stop) {
        stop.ThrowIfStopped();
        try {
            await StartGuiding.RestartWithoutRun(guider, new Progress<ApplicationStatus>(), stop.Token);
        } catch (OperationCanceledException) when (stop.Token.IsCancellationRequested) {
            // seen to below
        }
        if (!stop.Stopped && !stop.Token.IsCancellationRequested) {
            return;
        }
        guider.EndStartAfterMountStop(); // one that still looks for its star, which the stop below leaves alone
        try {
            await StopGuiding.BeforeMountMoveAsync(guider, CancellationToken.None).WaitAsync(GuiderStopLimit);
        } catch (TimeoutException) {
            Logger.Warning($"The guider did not say within {GuiderStopLimit.TotalSeconds:0} s that it stopped after a center that was ended.");
        }
        stop.ThrowIfStopped();
        stop.Token.ThrowIfCancellationRequested();
    }

    /// <summary>Why a centering failed: what the picture's stars say, a picture that did not match the sky, or a mount that
    /// did not settle on the target.</summary>
    private static string CenterFailure(OpenAstroAra.PlateSolving.PlateSolveResult? result) => result switch {
        { Stars: OpenAstroAra.PlateSolving.FrameStars.Blurred } =>
            OpenAstroAra.PlateSolving.FrameStarsJudge.Cause(result.Stars) + " Focus the telescope, then center again.",
        { Stars: OpenAstroAra.PlateSolving.FrameStars.HardlyAny } => OpenAstroAra.PlateSolving.FrameStarsJudge.Cause(result.Stars)!,
        { Coordinates: null } =>
            "The picture could not be matched to the sky, so the target is not centered. Check the focus, the exposure time and the plate solver.",
        _ => "Centering did not converge within the profile's attempt budget — the mount may still be off target; see the daemon log.",
    };

    // Extracted (not an inline lambda) so the wiring is unit-testable with mocked services. The body is
    // optional (a bare POST blind-solves); a nullable complex parameter makes Minimal API tolerate an empty body.
    public static async Task<IResult> SolveFrameAsync(Guid id, PlateSolveRequestDto? request, IFrameRepository frames,
            IPlateSolveService solver, OpenAstroAra.Profile.Interfaces.IProfileService profileService, CancellationToken ct) {
        var image = await frames.LoadImageDataAsync(id, profileService, ct);
        if (image is null) {
            return Results.NotFound();
        }
        var approx = await ResolveApproxCoordinatesAsync(id, request, frames, ct);
        // The user-driven solve: the one entry point that may learn the optics (#1136). A setup problem
        // (optics, solver) leaves PlateSolveService as a Refusal and RefusalHandler answers it (ADR 0022).
        var result = await solver.SolveImageAndLearnOptics(image, approx, progress: null, ct);
        return Results.Ok(ToDto(result));
    }

    /// <summary>Resolve the approximate sky position to seed a near-solve: an explicit, in-range body hint (both
    /// RA and Dec supplied) wins; otherwise the frame's own OBJCTRA/OBJCTDEC FITS headers; otherwise null → a
    /// blind solve. A lone RA or Dec, or an out-of-range pair, is treated as no hint (an incomplete or nonsensical
    /// pair can't center a search) and falls through — mirroring the header path's range guard for consistency.</summary>
    public static async Task<OpenAstroAra.Astrometry.Coordinates?> ResolveApproxCoordinatesAsync(
            Guid id, PlateSolveRequestDto? request, IFrameRepository frames, CancellationToken ct) {
        if (request?.ApproxRaHours is double raHours && request.ApproxDecDegrees is double decDeg
                && raHours is >= 0 and < 24 && decDeg is >= -90 and <= 90) {
            return new OpenAstroAra.Astrometry.Coordinates(
                raHours, decDeg, OpenAstroAra.Astrometry.Epoch.J2000, OpenAstroAra.Astrometry.Coordinates.RAType.Hours);
        }
        if (await frames.TryReadTargetCoordinatesAsync(id, ct) is (double raDegrees, double headerDec)) {
            return new OpenAstroAra.Astrometry.Coordinates(
                raDegrees, headerDec, OpenAstroAra.Astrometry.Epoch.J2000, OpenAstroAra.Astrometry.Coordinates.RAType.Degrees);
        }
        return null;
    }

    /// <summary>Map a solver result to the wire DTO. On an unsuccessful solve every field except Success is
    /// null — RA/Dec have no coordinate, and orientation/scale/radius are unsolved (would otherwise read 0). A
    /// "success" with no coordinates is a solver contract violation and is reported as a failure, not as a
    /// contradictory {success:true, ra:null}.</summary>
    public static PlateSolveResultDto ToDto(OpenAstroAra.PlateSolving.PlateSolveResult result) =>
        result.Success && result.Coordinates != null
            ? new PlateSolveResultDto(true, result.Coordinates.RA, result.Coordinates.Dec,
                result.PositionAngle, result.Pixscale, result.Radius)
            : new PlateSolveResultDto(false, null, null, null, null, null);
}