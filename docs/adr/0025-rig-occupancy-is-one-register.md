# Rig Occupancy is one register in the daemon

Status: proposed

## Context

The daemon asks "is something running on the rig?" in eight places, and the answers differ. Five storage routes, the stats catalog rebuild, filter-offset calibration and the Bahtinov readout ask the catalog run-session registry, which is empty for a run whose catalog session failed to open. Profile switch adds the sequencer's active runs, which leave out an aborting run. Restart when idle adds every run that is not terminal. Preflight's running list leaves out an aborting run. None of them knows about the Polar Align Routine or Center unless a site adds its own line. So a storage reformat checks less than a profile switch does, and a new routine is visible only where someone remembered to add it.

## Decision

We decided (2026-11-21, [#2141](https://github.com/open-astro/openastro-ara/issues/2141)) that Rig Occupancy, what is running on the rig and what each routine holds, is one register in the daemon (`RigOccupancy`). A routine registers once, in the composition root, with what it holds (the mount, the main camera, the Guide Camera, the focuser, the disk) and a reading of its own running state. Every busy question asks the register and names the holdings it cares about. One busy rule holds for a Session: a run that is not terminal is running, so starting, running, paused, awaiting the person and aborting all count. The catalog run-session registry stays as the Session's own bookkeeping and feeds the Session's reading. This slice registers the Session, the Polar Align Routine and Center. Then (2026-11-21, [#2143](https://github.com/open-astro/openastro-ara/issues/2143)) every other routine that holds a device or the disk registers too: End Night, filter-offset calibration, autofocus, the Bahtinov readout, guide-camera focus, the rotation readout, Live View and a storage copy. So does the plate-solve check of an unverified mount position ([#2173](https://github.com/open-astro/openastro-ara/issues/2173)), with the main camera and the Guide Camera but not the mount: it sends no motion, and a person's Home must go out during it. Then (2026-12-24) the Checklist's Guiding step registers, with the mount and the Guide Camera, and a guide dark build, with the Guide Camera; a build that only waits for the person's cap does not run. Each registers through a `RigOccupancy.Register…` helper, so the scan test reads the routines from the helpers.

We decided (2026-11-21, [#2142](https://github.com/open-astro/openastro-ara/issues/2142)) that the stop ladders read the same register. A routine also registers its stop, which returns once the routine has ended or can no longer move anything (a polar alignment stuck in a hung call is fenced by its takeover's bound, #2066). A ladder names what must be free, and the register stops every running routine that holds it, the mount's holders first, with a bound on each stop, and reports for each routine whether its stop returned in time. Emergency Stop and the shutdown ladder free everything; the safety park and the fault park free the mount. A ladder's own steps that do not stop a routine (stop the mount, park, warm the sensor) stay in the ladder. The Session registers no stop: each ladder ends or pauses runs in its own step, so a park that frees the mount does not abort the run it should pause. A guide dark build registers no stop either (2026-12-24). The guider has no command to cancel the dark library it shoots, which can take minutes, and a cover that Ara closed opens after that. A stop that returned at once would therefore say that the build has ended or can move nothing more when neither is true (rule 6), and a stop that waited would run out its bound and hold up the ladder's next steps. So the build counts as running, no ladder ends it and none waits for it. It gets a stop here when the guider can cancel a build.

We decided (2026-12-24) that `GET /server/busy` ("may this computer be updated now?") is built on the register. AlpacaBridge's update helper (planned) is to ask it before it stops the daemon or the guider. That question is wider than any other: it also counts what no routine holds (one exposure or a frame still being saved, a guider that guides or calibrates, a dark library or a defect map built from the calibration screens, a slewing mount, a package install, a storage helper) and a mount that only tracks, because nothing would stop that mount before the pier while the daemon is away. Tracking stays out of the register, so no other busy question changes. A connected mount whose Slewing or Tracking read fails counts as busy, because Ara cannot say that it stands still; a mount whose driver does not have the read gave its answer, so it does not hold up updates for good. Each routine registers the word this answer gives for it.

## Rules

1. A busy question asks `RigOccupancy` and names the holdings it cares about; it reads no run-session registry, run list or set of run states of its own. Scope: `OpenAstroAra.Server/Endpoints/SystemEndpoints.cs`, `OpenAstroAra.Server/Endpoints/StatsEndpoints.cs`, `OpenAstroAra.Server/Endpoints/ProfilesEndpoints.cs`, `OpenAstroAra.Server/Services/PlaceholderServerStateService.cs`, `OpenAstroAra.Server/Services/FilterOffsetCalibrationService.cs`. Checked by: review (a `HasAny`, `ActiveRunIdsAsync`, `UnfinishedRunIdsAsync` or list of run states in a busy check in these files).
2. A routine registers once, in the composition root, with what it holds and a reading of its own running state, and the register keeps no copy of that state. Scope: `OpenAstroAra.Server/Services/RigOccupancy.cs`, `OpenAstroAra.Server/Program.cs`. Checked by: review (an enter or exit call on the register, or a field in it that stores whether a routine runs).
3. A Session's run counts as running from start to a terminal state: paused, awaiting the person and aborting count. Scope: `OpenAstroAra.Server/Services/RigOccupancy.cs`, `OpenAstroAra.Server/Services/SequencerService.cs`, `OpenAstroAra.Server/Services/PreflightChecklistService.cs`. Checked by: `PreflightChecklistTest.The_running_list_counts_every_run_that_is_not_terminal`, `RigOccupancyTest.The_session_holds_the_rig_for_a_run_with_no_catalog_session`.
4. The register records that a routine holds the Guide Camera and never hands it over or refuses it; Guide Camera Custody (record 0016) decides who has it. Scope: `OpenAstroAra.Server/Services/RigOccupancy.cs`. Checked by: review (a custody call or a lease call in the register).

5. A stop ladder ends routines through `RigOccupancy.StopAsync` and names the holdings that must be free; it does not stop a registered routine through that routine's own service. Scope: `OpenAstroAra.Server/Services/EmergencyStopService.cs`, `OpenAstroAra.Server/Services/ReactionMountStops.cs`, `OpenAstroAra.Server/Services/ShutdownLadder.cs`. Checked by: `StopLadderScanTest.No_stop_ladder_names_a_registered_routine`, `CompositionRootSmokeTest.Every_composed_stop_ladder_reads_the_one_rig_occupancy`.
6. A routine's registered stop returns once the routine has ended or can no longer move anything, and that return is its confirmation; the register bounds each stop, stops the mount's holders first and reports every routine it stopped, and whether its stop returned in time. Scope: `OpenAstroAra.Server/Services/RigOccupancy.cs`. Checked by: `RigOccupancyTest.A_stop_ends_the_running_holders_mount_first_and_leaves_the_rest_alone`, `RigOccupancyTest.A_routine_that_does_not_stop_is_reported_and_the_next_one_still_stops`.
7. The Session and a guide dark build register no stop. Scope: `OpenAstroAra.Server/Services/RigOccupancy.cs`. Checked by: `RigOccupancyTest.The_session_is_not_stopped_through_the_register`, `RigOccupancyTest.No_stop_ladder_waits_for_a_guide_dark_build_that_the_guider_cannot_cancel`.
8. `GET /server/busy` reads only state the daemon already keeps. A reading that throws answers busy, and so does a connected mount whose last Slewing or Tracking read failed. A mount that only tracks is busy in this answer alone; the register holds no tracking. Scope: `OpenAstroAra.Server/Services/RigBusy.cs`, `OpenAstroAra.Server/Services/RigOccupancy.cs`, `OpenAstroAra.Server/Services/TelescopeService.cs`. Checked by: `RigBusyTest.A_mount_that_only_tracks_is_busy_here_and_free_for_every_other_question`, `RigBusyTest.A_reading_that_throws_is_busy_and_not_an_error`, `RigBusyTest.A_connected_mount_whose_slewing_or_tracking_cannot_be_read_is_busy`, review (a call to a device in `RigBusy`).

## Alternatives rejected

- **Enter and exit tokens**: a routine takes a token when it starts and gives it back when it ends. It reads well, but it is a second copy of each routine's state: the Polar Align Routine sets and clears its running state in about eight places, and a missed exit leaves the rig busy for good.
- **Keep one check per site, aligned by review**: no new module, but the eight sites drifted apart in exactly this way, and a new routine still needs a line at every site.
- **Ask the sequencer only**: one source for a Session, but the Polar Align Routine and Center stay invisible to every busy question.

## Consequences

- A run whose catalog session failed to open now refuses the storage routes, the stats rebuild, filter-offset calibration and the Bahtinov readout.
- An aborting run now refuses a profile switch and shows in Preflight's running list.
- Restart when idle and profile switch also wait for a Polar Align Routine or a Center; filter-offset calibration and the Bahtinov readout are also refused while either holds the main camera.
- The Polar Align Routine is registered as holding the main camera and the Guide Camera, because the register reads only whether it runs, not which camera a run uses.
- A refusal says which routine holds the rig ("polar alignment is running"), so the storage and profile-switch texts changed from "a sequence run is active" to "a sequence is running".

- Emergency Stop, the safety and fault parks and the shutdown ladder now end a Center, so its next attempt does not slew the mount again. Before, none of them knew Center.
- A routine whose stop does not return within the bound, or throws, is named in Emergency Stop's `failed_rungs` (`stop_polar_align`, `stop_centering`), and in the parks' and the shutdown's logs.

- Emergency Stop and the parks now end End Night, so a park or device step that it had not reached does not follow the stop. End Night's own shutdown ladder stops every other routine, never End Night itself.
- Emergency Stop and shutdown now end filter-offset calibration (the job, not only its autofocus run), the rotation readout, Live View and a storage copy.
- The busy questions now also wait for these routines. For example, the storage rescan and the stats rebuild wait for a storage copy, and a profile switch and restart when idle wait for Live View and for a storage copy. A refusal names the routine ("Live View is running", "autofocus is running").

- Emergency Stop, the safety and fault parks and the shutdown ladder now end the Guiding step.
- No ladder ends a guide dark build, as before. After an Emergency Stop the build goes on, and a cover that Ara closed for it opens at its end. The build's own Stop button ends it sooner, but the library the guider shoots at that moment finishes first, and the cover opens after that.
- A person's GoTo, park and Find Home are refused while the Guiding step runs, as they are during a Center (record 0026). The step's own GoTo leaves out its own hold of the mount, and no other.
- A profile switch, restart when idle and filter-offset calibration now also wait for, or are refused during, the Guiding step and a guide dark build.
- A dark library or a defect map built from the calibration screens is busy for `GET /server/busy` alone; the other busy questions do not see it, as before.
- A mount that Ara lost the connection to, or that somebody switched off, does not count as busy, so `GET /server/busy` can say the rig is free while that mount still tracks. The updater has to check the mount on its own bridge too.

## How to reverse

Put a check back at each busy question and delete `RigOccupancy`. The costly part is not the code: each site has to choose its own state set again, and every new routine has to be added at each one.

## Links

- [#2141](https://github.com/open-astro/openastro-ara/issues/2141), [#2142](https://github.com/open-astro/openastro-ara/issues/2142), [#2143](https://github.com/open-astro/openastro-ara/issues/2143)
- [#1951](https://github.com/open-astro/openastro-ara/issues/1951) (restart when idle)
- ADR 0016 (Guide Camera custody)
