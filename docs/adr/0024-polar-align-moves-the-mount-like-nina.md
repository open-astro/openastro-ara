# Polar Align moves the mount the way NINA does, with a short list of added guards

Status: proposed

## Context

On 2026-11-19 Polar Align drove the RC51 rig (an iOptron HAE29C on AlpacaBridge) into its pier ([#2048](https://github.com/open-astro/openastro-ara/issues/2048)). Every stage started with Find Home, and the routine took AlpacaBridge's "at Home" flag as proof of where the mount was. With `use_home` off, each later stage sent a GoTo back to an RA/Dec cached at run start. Stop did not stop it. The same night the mount woke at a false zero ([#2070](https://github.com/open-astro/openastro-ara/issues/2070)), and Ara's 0.2′ readout disagreed with the 16′ guiding residual ([#2072](https://github.com/open-astro/openastro-ara/issues/2072)).

Ara's Polar Align is a port of NINA's Three Point Polar Alignment plugin (`isbeorn/nina.plugin.polaralignment` at `e5afbf54`). Its only motion is `MoveToNextPoint` (`PolarAlignment/Instructions/PolarAlignment.cs` 985-1042): one East/West setting picks the sign, `MoveAxis(Primary, ±rate)` at the fastest supported rate at or below the request, poll RA every 100 ms until the distance is turned, a failsafe timeout of 2 × distance / rate, then `MoveAxis 0`, wait while `Slewing`, settle, tracking on; any exception sends `MoveAxis 0`. NINA has no counterweight model, start band, pose envelope or motion budget.

The first fix plan (ARA-1 to ARA-19 on #2048, then a 16-PR plan for `stable/1.0`) added layers NINA never needed, and each layer raised design questions. On 2026-11-21 the maintainer set NINA parity as the baseline: what NINA does is the answer, and Ara adds a guard only where a real incident made it a must.

## Decision

We decided (2026-11-21, [#2048](https://github.com/open-astro/openastro-ara/issues/2048)) that Polar Align moves the mount the way NINA's `MoveToNextPoint` does, and that Ara's additions are the guards listed in the Rules below, each of which landed on `stable/1.0`. Nothing else is added for parity's sake.

What landed, by plan step:

- Start like NINA, the sweep bound and the confirm step ([#2089](https://github.com/open-astro/openastro-ara/pull/2089)).
- Emergency Stop's latch and the end on any stop from outside ([#2097](https://github.com/open-astro/openastro-ara/pull/2097)).
- PR 1, the stop-contract holes ([#2112](https://github.com/open-astro/openastro-ara/pull/2112)).
- PR 2, named stop reasons and an unconfirmed stop that blocks motion ([#2118](https://github.com/open-astro/openastro-ara/pull/2118)).
- PR 3 and 5, one measurement per Start, the camera and frames per point ([#2116](https://github.com/open-astro/openastro-ara/pull/2116), [#2124](https://github.com/open-astro/openastro-ara/pull/2124)).
- PR 4, the settings section loaded before it is saved ([#2114](https://github.com/open-astro/openastro-ara/pull/2114)).
- PR 6, fresh mount reads ([#2119](https://github.com/open-astro/openastro-ara/pull/2119)).
- PR 7, one motion owner for the whole run ([#2123](https://github.com/open-astro/openastro-ara/pull/2123)).
- PR 8, the move guards, the arrival check and the field-rotation check ([#2128](https://github.com/open-astro/openastro-ara/pull/2128)).
- PR 10, the mount clock gate ([#2087](https://github.com/open-astro/openastro-ara/pull/2087), [#2120](https://github.com/open-astro/openastro-ara/pull/2120)).
- PR 11, the pre-flight list and the per-mount clearance confirm ([#2129](https://github.com/open-astro/openastro-ara/pull/2129)).
- PR 14, the Polar Aligner's verified stop and caps ([#2115](https://github.com/open-astro/openastro-ara/pull/2115)).
- PR 15, each fit's uncertainty ([#2131](https://github.com/open-astro/openastro-ara/pull/2131)).
- PR 13, the refusals `polar-align-site-not-set`, `polar-align-alt-az-mount` and `polar-align-cannot-move-axis` ([#2159](https://github.com/open-astro/openastro-ara/pull/2159)).
- PR 9, the East/West setting and a saved motor direction ([#2157](https://github.com/open-astro/openastro-ara/pull/2157)); its rig check P0-6 passed on 2026-11-21.

There is no manual mode. The hand-turn mode that [#2121](https://github.com/open-astro/openastro-ara/pull/2121) added (NINA's manual mode) was removed by [#2174](https://github.com/open-astro/openastro-ara/pull/2174) (#2170): Ara is about automation (the maintainer, 2026-11-21). A mount that cannot move its RA axis is refused, with no fallback.

Dropped on 2026-11-21 as beyond NINA parity: PR 12 (the counterweight limit and the start band, [#2065](https://github.com/open-astro/openastro-ara/issues/2065)) and the rest of the old PR 13 (the pose envelope, the motion budget, the fork-mount opt-in, the pier-side checks and the `motionsafety` marker). #2065 was closed as NINA parity; #2068 was closed as done by #2129.

Where Ara differs from the ARA spec on #2048, on purpose (the maintainer's re-spec, 2026-11-20): Stop answers after the stop is verified, not with an immediate 202; AbortSlew is sent before `MoveAxis 0`; `MoveAxis 0` is sent while adjusting too; Polar Align turns tracking on while it measures, as NINA does; Guiding taking the camera hands tracking back; an unconfirmed stop is reported as `failed` with `mount_did_not_stop`. Where Ara differs from NINA, on purpose: NINA's 2× timeout ends the turn and goes on, Ara's fails the run (`slew_timeout`); NINA trusts the cached position, Ara reads the driver (#2070's false zero); NINA's direction is a setting only, Ara also learns the motor's sign once per driver (ASCOM leaves the sign of a positive rate to the driver, AlpacaBridge #2424).

The maintainer's choices on the way (2026-11-20 and 2026-11-21, on #2048 and the pull requests):

- Polar Align holds the mount for the whole run, adjusting included.
- A sync is refused during a run.
- ARA-13 accepts a field turn within 10° of 0° or of the turn the geometry predicts.
- "Rough first" is offered only after `seed_solve_failed`.
- The clearance check blocks every start; there is no hand-turn start to exempt.
- A clearance confirmation is one tap with no angle to enter (#2165): it lasts per mount, inside each profile, for the reach it confirmed (how far the run turns RA each way, the direction test included), a bigger reach asks again, and it can be taken back.
- Start stays enabled while the pre-flight list is loading (the daemon checks every row at Start).
- Done is always allowed, and "aligned" is shown only when error + 2σ is within the tolerance.
- The σ floor is 0.15 px × the solving camera's pixel scale, 1″ when the scale is unknown.
- The East/West setting picks the way only at a new sweep origin, and the confirm step that names direction and distance is "shown before motion".
- The aligner travel cap is max(3 × first offset + 30′, 10′).

No request flag lifts these guards. `force` on `POST /equipment/telescope/slew` lifts only the `run_in_progress` answer, and `polar-align-moving-mount`, `below-horizon-limit` and `counterweight-limit` (the GoTo-wide refusal of #2073, not the dropped #2065 limit) are thrown before it is read. A Polar Align start has no `force` field.

On 2026-11-24 the guards above made Polar Align fail 15 runs in a row on the rig, most on a mount reading that came late over Wi-Fi. The maintainer re-specified it ([#2192](https://github.com/open-astro/openastro-ara/pull/2192)): Home, Start, three points from two timed RA turns, the knobs, Done, then Home, a verify measurement and Home again. The pre-flight list, the clearance and start confirms, the sweep origin, the saved motor directions, the move guards that read the mount during a turn and "Move to start position" (#2189) were removed; the plate solves judge each turn. It passed on the rig on 2026-11-25 (1.6′ ± 0.7′ at the verify). On 2026-12-15 the maintainer added NINA's wait for the mount to stand still after a turn's stop ([#2067](https://github.com/open-astro/openastro-ara/issues/2067)); a late or failed reading is read again there and fails nothing.

## Rules

1. Polar Align moves the mount only by timed `MoveAxis(Primary)` turns of its planned step and, on a mount whose CanFindHome is true, its own Find Home after Done; it never sends a GoTo, a Dec move or an unpark, and a parked mount is refused. Scope: `OpenAstroAra.Server/Services/PolarAlignService.cs`, `OpenAstroAra.Server/Services/PolarAlignService.Turn.cs`, `OpenAstroAra.Server/Services/PolarAlignService.Chain.cs`. Checked by: `PolarAlignServiceTest.A_parked_mount_is_refused_before_anything_moves_and_is_never_unparked`, `PolarAlignServiceTest.A_start_turns_twice_by_its_step_the_way_the_profiles_east_direction_says`.
2. On a mount whose CanFindHome is true, Start that does not read AtHome is refused as `polar-align-not-home`; a mount that cannot find Home starts where it is. Scope: `OpenAstroAra.Server/Services/PolarAlignService.cs`. Checked by: `PolarAlignServiceTest.A_start_away_from_Home_on_a_mount_that_can_find_Home_is_refused_as_not_home_and_moves_nothing`, `PolarAlignServiceTest.A_start_on_a_mount_that_cannot_find_Home_is_accepted_whatever_it_reports_about_Home`.
3. A stop wins over any motion that races it: Emergency Stop latches before its other steps, any stop count Polar Align did not raise ends the run as `slew_aborted_externally`, and a GoTo whose PUT returns after a stop is aborted again. Scope: `OpenAstroAra.Server/Services/TelescopeService.cs`, `OpenAstroAra.Server/Services/EmergencyStopService.cs`, `OpenAstroAra.Server/Services/PolarAlignService.MountStop.cs`. Checked by: `TelescopeRestGotoTrackingTest.Abort_racing_a_delayed_slew_PUT_aborts_again`, `EmergencyStopServiceTest.Execute_LatchesTheStopInTheMount_BeforeTheEventAndTheRunAbort`, `PolarAlignServiceTest.A_pad_stop_mid_turn_ends_the_run_and_the_motor_is_not_restarted`.
4. Every end of a run that keeps the mount sends AbortSlew when a motor move or Find Home may be running, and `MoveAxis 0` on both axes, and confirms the stop on readings the mount sampled after it, whatever their age, each read bounded by 3 s; a stop it cannot confirm ends the run `failed` with `mount_did_not_stop` and marks the position unverified, which refuses GoTo, Park and Polar Align while it stands; a confirmed Home clears it. Scope: `OpenAstroAra.Server/Services/PolarAlignService.MountStop.cs`, `OpenAstroAra.Server/Services/TelescopeService.PoseTrust.cs`. Checked by: `PolarAlignServiceTest.A_stop_is_confirmed_on_readings_that_arrive_4_s_late_but_were_sampled_after_it`, `PolarAlignServiceTest.A_stop_is_not_confirmed_on_readings_the_mount_sampled_before_it`, `PolarAlignServiceTest.Pose_unverified_after_mount_did_not_stop_blocks_motion`, `TelescopePositionUnverifiedTest.Home_runs_while_unverified_but_GoTo_and_Park_stay_refused`.
5. A turn runs the RA motor at the fastest supported rate at or below 3°/s for step ÷ rate seconds on a 3 s motor lease renewed every second while the lease granted ends before the turn does, then stops it and waits, as NINA does, to see the mount stand still (two readings 1.5 s apart, not slewing, at the same place, after a stop the mount took; where the driver stamps its readings, from samples of the mount 1.5 s apart; a driver that still says slewing is overruled once the place has not changed for 6 s) and for the 2.5 s settle; the stop is sent again every 2 s while the mount is not seen still, and a late or failed reading is read again; a mount that still turns after three stops, or is not seen still within 20 s, ends the run through the confirmed stop of rule 4 with no frame taken; no mount reading steers a turn, and the plate solves alone say where the mount went. Scope: `OpenAstroAra.Server/Services/PolarAlignService.Turn.cs`. Checked by: `PolarAlignServiceTest.A_turn_runs_the_RA_motor_at_the_matched_rate_for_degrees_over_rate_and_then_stops_it`, `PolarAlignServiceTest.A_mount_whose_readings_hang_fail_are_stale_or_make_no_sense_still_measures_on_the_solves`, `PolarAlignServiceTest.A_turns_stop_that_is_lost_is_sent_again_and_no_frame_is_taken_while_the_mount_turns`, `PolarAlignServiceTest.A_mount_that_turns_on_after_three_stops_ends_the_run_with_no_frame_and_is_stopped_by_the_exit`, `PolarAlignServiceTest.A_mount_that_gives_no_reading_after_a_turn_ends_the_run_at_the_window_with_no_frame`, `PolarAlignServiceTest.An_old_reading_served_while_the_link_stalls_is_not_taken_for_a_mount_that_stands_still`, `PolarAlignServiceTest.A_mount_that_reports_Slewing_while_it_tracks_counts_as_still_once_its_place_has_not_changed_for_6_s`.
6. Polar Align holds the mount's one motion owner from Start to the end of its run, during which the REST GoTo, sync, Center, Home and Park routes refuse with `polar-align-moving-mount` whatever `force` says; Emergency Stop, Stop Mount, AbortSlew, a rate-0 MoveAxis, tracking off and the safety, fault and shutdown parks are never refused. Scope: `OpenAstroAra.Server/Services/TelescopeService.MotionOwner.cs`, `OpenAstroAra.Server/Services/PolarAlignService.MotionOwner.cs`, `OpenAstroAra.Server/Endpoints/EquipmentEndpoints.cs`. Checked by: `EquipmentEndpointsSlewTest.A_goto_or_sync_while_polar_align_turns_the_mount_is_refused`, `TelescopeMotionOwnerTest.Emergency_Stop_and_the_safety_park_go_through_while_Polar_Align_holds_the_mount`, `PolarAlignServiceTest.Polar_Aligns_own_Find_Home_is_not_refused_by_its_own_hold_and_is_not_read_as_a_stop_from_outside`.
7. The three-point fit fails as `axis_fit_failed` when a solved turn is under 0.3× or over 3× the turn the mount was told, or when two points are under 20″ apart. Scope: `OpenAstroAra.Server/Services/PolarAlignService.Stages.cs`. Checked by: `PolarAlignServiceTest.A_solved_turn_under_0_3_or_over_3_times_the_told_10_degrees_is_refused`, `PolarAlignServiceTest.Three_frames_of_the_same_field_are_refused_and_a_camera_a_little_further_off_the_axis_fits`.
8. Done runs stop, Find Home, the verify measurement and Find Home again; a mount that cannot find Home verifies with two turns back, and a Find Home that fails ends the run `failed` with `home_failed`, the mount stopped and the hold released. Scope: `OpenAstroAra.Server/Services/PolarAlignService.Chain.cs`. Checked by: `PolarAlignServiceTest.Done_stops_the_mount_sends_it_Home_verifies_and_returns_Home_with_the_events_in_order`, `PolarAlignServiceTest.A_mount_that_cannot_find_Home_verifies_with_two_turns_back_and_no_Home`, `PolarAlignServiceTest.A_Find_Home_that_fails_ends_the_run_failed_with_home_failed_the_mount_stopped_and_the_hold_released`.
9. Every stop of the Polar Aligner is verified (Stop, then Status polled for a reading where neither axis moves, at most three sends in 3 s); an unconfirmed one is owed and blocks Resume and Home, and a run keeps each axis's net travel within max(3 × its first offset + 30′, 10′) and sends at most 40 moves. Scope: `OpenAstroAra.Server/Services/PolarAligner.cs`, `OpenAstroAra.Server/Services/PolarAlignerService.cs`, `OpenAstroAra.Server/Services/PolarAlignService.Aligner.cs`. Checked by: `PolarAlignerServiceTest.Aligner_stop_is_retried_until_the_device_reports_still`, `PolarAlignServiceTest.Aligner_stop_not_confirmed_is_reported_and_owed`, `PolarAlignServiceTest.Aligner_stops_at_the_run_travel_cap`.
10. Each readout shows its 1σ. "Aligned" and the verify verdict use error + 2σ against the tolerance. The σ never holds Done back. Scope: `OpenAstroAra.Server/Services/PolarAlignService.Uncertainty.cs`, `client/openastroara_client/lib/widgets/imaging/polar_align_readout.dart`, `client/openastroara_client/lib/widgets/imaging/polar_error_rating.dart`. Checked by: `PolarAlignServiceTest.A_check_verdict_rates_the_error_plus_twice_its_sigma_so_0_2_plus_or_minus_1_3_is_not_excellent`, `PolarAlignServiceTest.Done_inside_the_tolerance_completes_even_while_the_error_plus_two_sigma_is_over_it`.

## Alternatives rejected

- **The full ARA-1 to ARA-19 spec** (a counterweight model, a start band, a pose envelope, a motion budget, a fork opt-in, pier-side checks): it covers poses NINA users never meet, needs a per-mount clearance measurement before any run, and raised a design question per layer. Starting every run from Home, turning RA only and judging each turn on the solves keeps a run from walking into the pier.
- **NINA's code as it is, with no additions**: its 2× timeout carries on, it steers by the cached position (the #2070 false zero), its stop is not verified, and nothing stops a GoTo beside the turn. Each of those is a cause of the #2048 incident.
- **NINA's own start GoTo** (Alt = latitude + 2°, Az 1°): it needs a verified mount clock, AlpacaBridge #2395 and a pier-side read after the slew; Ara starts every run from the mount's Home (rule 2) and moves no Dec.
- **The motion owner only while a turn runs** (ARA-2 as written): a GoTo between turns, during a solve or while adjusting, would move the mount between the points of one measurement.
- **A manual (hand-turn) mode, as NINA offers**: Ara is about automation; a mount that cannot turn its own RA axis is refused (the maintainer, 2026-11-21, #2170).
- **A `force` that lifts the Polar Align refusals**: it would put back the two-commands-at-once case the owner exists to stop.

## Consequences

- A change to Polar Align's motion is reviewed against NINA's `MoveToNextPoint` first; a guard beyond this list needs an incident and a new record or an edit of this one.
- The dropped layers' five placeholder pre-flight rows (`motionsafety`, `pier_side`, `pose_envelope`, `start_cw_angle`, `turn_step`) were removed by #2159; the pre-flight list itself was removed on 2026-11-24.
- A run on a new mount needs nothing set up first: the user taps Home, then Start.
- The rig checks on #2048 (the stop traces P0-3/4/5, the motor sign P0-6, the staged 5°/10°/30° runs) tune the timings in the Rules; a tuned number is an edit of this record.
- `stable/1.0` holds this work alone; one merge of `stable/1.0` into `master` carries it there.

## How to reverse

Each guard is its own partial class or check, so one can be removed by deleting it, its refusal cause from `RefusalCatalog` and `openapi.yaml`, its sentences from the two arb files and its tests, then editing this record. Going back to the full ARA spec means building the dropped #2065 layers (a counterweight model, a measured clearance per mount, a start band) and a pre-flight list for them. Going back to the pre-#2048 routine (Find Home and GoTo between stages) is not a reversal anyone should make: it is the cause of the incident.

## Links

- [#2048](https://github.com/open-astro/openastro-ara/issues/2048) (the incident, the re-spec and the decisions)
- [#2066](https://github.com/open-astro/openastro-ara/issues/2066), [#2067](https://github.com/open-astro/openastro-ara/issues/2067), [#2069](https://github.com/open-astro/openastro-ara/issues/2069), [#2071](https://github.com/open-astro/openastro-ara/issues/2071), [#2072](https://github.com/open-astro/openastro-ara/issues/2072), [#2081](https://github.com/open-astro/openastro-ara/issues/2081), [#2082](https://github.com/open-astro/openastro-ara/issues/2082), [#2083](https://github.com/open-astro/openastro-ara/issues/2083)
- NINA's Three Point Polar Alignment, `isbeorn/nina.plugin.polaralignment` at `e5afbf54`, `PolarAlignment/Instructions/PolarAlignment.cs` 985-1042
- ADR 0022 (each refusal cause is declared once)
- [`design/PORT_PLAYBOOK.md`](../../design/PORT_PLAYBOOK.md) §45.11, §45.17
- [`design/API_CONTRACT.md`](../../design/API_CONTRACT.md) (the 2026-11-19 to 2026-11-21 Polar Align entries)
