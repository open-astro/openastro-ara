# OpenAstro Ara — API contract design log

Append-only design log for the server↔client REST + WebSocket API. One entry per endpoint or wire-shape decision.

**Still live (kept when the other design-status docs were retired on 2026-09-28).** Since #1131 `OpenAstroAra.Server/openapi.yaml` is a generated snapshot of the daemon's own OpenAPI document (every mapped REST route; `OpenApiContractSnapshotTest` fails CI when it drifts), so the REST contract is that file plus the endpoint sources under `OpenAstroAra.Server/Endpoints/`. What the generator cannot express — the WebSocket wire protocol — lives in the section at the end of this file. Append an entry here in the PR that adds or changes a wire shape; breaking changes inside `/api/v1/` (permitted within v0.x) are recorded here too.

This file captures the *reasoning* behind each contract decision — DTO shapes, idempotency choices, WebSocket event taxonomy, error-shape conventions — for future contributors who need to understand "why does endpoint X look like this."

---

## 2026-05-26 — Phase 5: initial OpenAPI 3.1 contract

**Endpoint(s) or area:** entire `/api/v1/*` surface

**Decision:** hand-written `OpenAstroAra.Server/openapi.yaml` covering 6 endpoint groups (Server, Equipment, Sequence, Image, Log, Stream). Equipment + Sequence + Image + Log return JSON; Image preview returns JPEG bytes; Image FITS returns FITS bytes; Stream documented in description-form (OpenAPI 3.1 paths can't express WebSocket — see §60.9 for the live taxonomy).

**Reasoning:**
- Each endpoint group corresponds to a phase (Equipment=6, Sequence=7, Image=8, Log+Stream=9). Defining the full contract upfront lets each subsequent phase implement against a stable target.
- Operation endpoints (connect, sequence start/pause/abort, etc.) return 202 with an `OperationAccepted` body containing `operation_id`. Live progress comes via WebSocket `operation.*` events. Avoids blocking long-running operations on the HTTP response.
- `Problem` shape follows RFC 7807. Validation errors include a `field`/`code`/`message` triplet per error per §73.
- `Frame` schema includes `quality_score` per §50.10 (composite scoring) — present even though the implementation lands in Phase 8.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml`

**Related:** PORT_PLAYBOOK.md §9, §60.9 (WS taxonomy), §73 (error shape), §50.10 (quality score)

---

## 2026-12-31 — The alarm switch in the bedtime check: `alarm_sound_enabled` (#2467)

`GET /api/v1/preflight/today`: `alarm_sound_enabled` is now `notifications.sound_alert` of the active profile, the one switch the app's alarm obeys (false when it cannot be read); before, it was a notification preference that no app writes. Name and type are unchanged.

---

## 2026-12-15 — #1589 rig night: `meridian_flip_unconfirmed` on the run status

**Endpoint(s) or area:** `GET /api/v1/sequences/{id}/state` (`SequenceRunStateDto`) and every `sequence.*` frame that carries the run status gain `meridian_flip_unconfirmed` (bool, default false).

**Decision:** true from the alert of a flip on a profile with no confirmed flip (§58.8) until the mount moves: through the 60 s notice and the wait for the meridian after it. False at the flip slew, when a Stop, an Abort or a refusal ends the flip, on a run that is over, and always on a profile with a confirmed flip. A Pause does not end a flip (a half-done flip is never cut short): the mount still moves after it, and the field stays true until then. `meridian_wait_seconds_left` counts to the same moment. The field does not depend on `reason_code`: while a `tracking_lost` hold keeps the reason, the seconds are null and this field still says what is coming.

**Reasoning:** the alert is one notification. On the rig the mount moved 10 min 36 s after it, and a client that connected in between, or whose user closed the alert, had nothing to warn with. A client can keep a warning with a Stop button up while this is true.

**Compatibility:** additive. A client reads a missing field as false (an older daemon).

**Spec ref:** §58.8; `MeridianFlipExecutor.WaitStatus.Unconfirmed`, `SequencerService` (`ToDto`, `EmitAsync`).

**Related:** #1589, #1747; tests `SequencerServiceTest`, `MeridianFlipExecutorTest`.

---

## 2026-12-15 — #1589 rig night: an unconfirmed flip counts down to the mount's move

**Endpoint(s) or area:** `GET /api/v1/sequences/{id}/state` and the `sequence.*` frames during the notice of an unconfirmed flip (§58.8), and the text of its critical notification. No new keys, codes or events.

**Decision:** during the 60 s notice the run status is the meridian wait: `reason_code` `meridian`, `meridian_wait_seconds_left` = what is left of the notice plus the wait for the meridian after it, and `reason_text` "Meridian flip — not confirmed yet, the mount moves in 10:36". Before, the notice had no reason and no seconds, and its text counted 60 s down. The wait then goes on from the same number as "Passing meridian — …". The notification says "The mount moves in about 10 min 36 s" ("in 60 s" when no wait follows): a duration, since the rig's clock and time zone may differ from the app's. Nothing about the timing of the flip changes.

**Reasoning:** on the rig the alert said "A flip starts in 60 s" and the mount moved 10 min 36 s later (12 min 3 s at the second flip).

**Compatibility:** `meridian` and the seconds are read by clients already. During the notice the mount still tracks and the guider still guides.

**Spec ref:** §58.8; `OpenAstroAra.Server/Services/MeridianFlipExecutor.cs` (`AnnounceUnconfirmedFlip`).

**Related:** #1589, #1747, #1783; test `MeridianFlipExecutorTest`.

---

## 2026-12-15 — #1589 rig night: guiding started from the panel while a run waits

**Endpoint(s) or area:** `POST /api/v1/equipment/guider/start` and `POST /api/v1/sequences/{id}/resume`. No new routes, keys, codes or events; `openapi.yaml` does not change.

**Decision:** the run stays paused; only Resume moves it on. A panel start follows the plan's rule for a new calibration (the other side of the pier) instead of always reusing the one in the guider. When it ends well and a run is `paused` or `paused_awaiting_user`, one Info notification says "Guiding works. The run is still paused: press Resume." Whatever way it ends, a run held by a failure gets its unattended-shutdown clock back with the full wait, since the POST itself counted as user activity and cancelled it; a user's own pause and a plan's prompt have no clock and get none.

A Resume that arrives while a start of guiding still runs (star, calibration, settle) is accepted and the run reads `running` with "Resumed — waiting for the guider to finish starting". The gate stays shut, and nothing is sent to the mount, until that start has ended, well or not; the guider client gives up a calibration that makes no progress. A Pause or Stop ends the wait at once. After a failed flip, or a flip whose guiding did not come back, the Resume is refused instead: the run stays `paused_awaiting_user` with "The guider is still starting or calibrating, so Ara does not move the mount. Press Resume when it guides", because the sky, horizon and meridian checks made for its go-to would be minutes old.

**Reasoning:** on the rig the run paused at Start Guiding, guiding was started from the panel and calibrated for 332 s, and nothing said that the run still waited. A Resume in those minutes would have slewed in the middle of the calibration.

**Compatibility:** older clients show the description and the notification as they are.

**Spec ref:** `OpenAstroAra.Server/Services/SequencerService.PanelGuiding.cs`, `GuiderService.StartGuidingAsync`, `IGuiderPort.IsStartingGuiding`.

**Related:** §38.10, §58.12, #1589; tests `GuiderPanelStartTest`, `SequencerResumeRefinementTest`, `SequencerFlipResumeTest`.

---

## 2026-12-15 — #1589 rig night: the refocus on Resume stands in for the plan's next autofocus

**Endpoint(s) or area:** `POST /api/v1/sequences/{id}/resume` with `refocus: true`, and what the run does next. No wire shape change; `openapi.yaml` does not change.

**Decision:** when the Resume autofocus converged, the paused target's next unfinished step that matters is looked up in order. Guiding starts and stops, dithers, waits, cooling, tracking and camera settings are passed over. If that step is a Run Autofocus, it is skipped once, with the status "Autofocus skipped: focused on Resume N min ago". It runs as usual when the Resume focus is 15 minutes old or more, the focuser position or the filter is not what that autofocus left, the focuser cannot be read, a later Resume came first, or the Resume autofocus failed. A frame, a filter change, a mount or rotator move, a focuser move, an unknown step or a loop that may come round again before it also means that it runs. The mark lives in memory only, never in the plan.

**Reasoning:** on the rig the run focused on Resume and again two steps later, 3 minutes for the same answer.

**Compatibility:** none needed.

**Spec ref:** `OpenAstroAra.Server/Services/SequencerService.ResumeRefinement.cs` (`NextPlannedAutofocus`), `OpenAstroAra.Sequencer/SequenceItem/Autofocus/RunAutofocus.cs`.

**Related:** §38.10, #1589; tests `SequencerResumeRefinementTest`, `RunAutofocusRetryTest`.

---

## 2026-12-15 — #1589 rig night: a flip goes to the run's own target

**Endpoint(s) or area:** `GET /api/v1/sequences/{id}/state` and the `sequence.*` frames: one more sentence under `reason_code` `meridian_refused`. No new routes, keys, codes or events; `openapi.yaml` does not change.

**Decision:** the flip's target is read from the block that runs outward, and the nearest container that says anything decides. In it the last step that moved the mount wins, also one inside a block before the running part: a go-to (Slew to RA/Dec, Center and Rotate) gives the target, while a Slew to Alt/Az, a park, a Find Home or another target's own block means the plan names none. With no such step, the container's own target counts (deep-sky container, `AboveHorizonCondition`), unless its go-to is still to come: then the search goes on outward. A deep-sky container's target stands for its go-tos. A go-to and a horizon condition that differ (one was edited) mean the go-to. Resume and the star-lost re-center read a block the same way, and a panel inside a target block is the target, not the block around it. Only where the plan names no target does the flip go to the mount's reported position. When the mount points more than 1° from that target, the target's own hour angle at the flip must be past the profile's minutes after the meridian; otherwise the flip is refused before anything is sent to the mount or the guider: a critical alert, `meridian_refused` with "Flip refused: the mount points N° away from the run's target, …", and the run pauses awaiting the user. This holds with flip safety off too. Resume takes the mount back to the target first, as after any failed flip. A flip that comes due when the next step is a go-to 30 minutes of hour angle or more away waits for that go-to, and the trigger is asked again after it: in a plan with the trigger on the target block, the mount is still at the target before then.

**Reasoning:** on the rig both flips logged "No target information available for flip" although the plan had a target, and flipped to the mount's own reading, 1.4 arcmin off; the check after the flip then measured against that wrong point. The time of a flip comes from where the mount points, so a target far from there has to be checked by itself.

**Compatibility:** none needed; clients show `reason_text` as it is.

**Spec ref:** `OpenAstroAra.Sequencer/Utility/ItemUtility.cs` (`RetrieveTargetCoordinates`), `Trigger/MeridianFlip/MeridianFlipTrigger.cs`, `OpenAstroAra.Server/Services/MeridianFlipExecutor.cs` (`TargetPlaceCheck`).

**Related:** #1589, #1890; tests `MeridianFlipTriggerTargetTest`, `MeridianFlipExecutorTest`.

---

## 2026-12-15 — #1589 rig night: the Dec direction is learned from measured calibrations only

**Endpoint(s) or area:** `cal_flip_requires_dec_flip` of the guider's advanced settings, as a meridian flip writes it. No wire shape change.

**Decision:** the daemon reads a calibration when the guider reports it complete and keeps it with the mount's pier side (`IGuiderPort.GetMeasuredCalibrationAsync`). A flip learns "Meridian flip reverses Dec" only from two of these: one taken on the side the mount was on before the flip, which the guider still holds (both angles within 1°), and a new one after it. A clear, a failure, a restore, a new calibration or a new guider connection drops the record. Without both, the setting stays unknown and the next flip calibrates again.

**Reasoning:** the guider turns a calibration from the other side by itself and rewrites its pier side, so the result looks like a calibration of a mount that keeps Dec. Comparing it with a real one would save the guider's own guess for good. Guider 2.2.0 does not say the pier side at all, so the mount's is used.

**Spec ref:** `OpenAstroAra.Server/Services/GuiderService.MeasuredCalibration.cs`, `MeridianFlipExecutor.cs` (`ReadMeasuredBeforeFlip`, `LearnDecDirection`), `MeridianFlipPolicy.cs` (`IsStillThe`).

**Related:** #1589; tests `MeridianFlipExecutorTest`, `GuiderMeasuredCalibrationTest`.

---

## 2026-12-15 — #1589 rig night: a start of guiding ends with its calibration

**Endpoint(s) or area:** `POST /api/v1/equipment/guider/start` (`guider.operation_complete`), `guider.event`, the run state when Start Guiding or the meridian flip cannot guide. No new route, no wire shape change.

**Decision:**
- A `CalibrationFailed` from the guider ends the running start at once, with the guider's reason. The daemon then ends the guide request the guider keeps open (`stop_capture`, `Stopped`, its `SettleDone`), so the next start is not refused. A start that is still refused for an open request ends that request and asks once more.
- "Calibration manually stopped" is a stop, not a failure: no `calibration_failed` marker. The `SettleDone` error that answers the daemon's own stop is not a warning, and a start ended that way reports "guiding was stopped".
- A calibration without a step for 90 s, or three times its longest step if that is longer (at most 5 minutes), ends the start. A calibration that steps on has no limit, and the time to wait for guiding no longer counts it.
- A second start waits for the running one only while that one shows signs of life (2 minutes).
- Start Guiding and the flip's guider step do not ask a second time after a calibration that failed or a guider that was stopped (`GuidingNotStartedException.EndedForGood`). Every other refusal keeps its one quiet retry, also a guide camera that failed during the calibration: guider 3.0.0 reports that with `CalibrationFailed` too, with its "camera error: …" reason.

**Reasoning:** on the rig night of 2026-12-15 the calibration failed after 203 s, Ara noticed 301 s later, and its second try was refused with "Cannot initiate guide while guide is in progress". Guider 2.2.0 and 3.0.0 both send no `SettleDone` after a failed calibration and both calibrate on without end when the star is lost.

**Spec ref:** `OpenAstroAra.Equipment/Equipment/MyGuider/PHD2/PHD2Guider.GuideStart.cs`, `OpenAstroAra.Sequencer/SequenceItem/Guider/StartGuiding.cs`, `OpenAstroAra.Server/Services/MeridianFlipExecutor.cs` (`GuidingRefusedAfterFlip`).

**Related:** #1589, #1664, #1875; tests `GuiderCalibrationFailureTest`, `StartGuidingPauseTest`, `MeridianFlipExecutorTest`.

---

## 2026-12-16 — Bias on file can be shot again: `include_covered_bias`

**Endpoint(s) or area:** `POST /api/v1/calibration/sessions/{id}/matching-flats` (`MatchingFlatsRequestDto.include_covered_bias`, boolean, default false).

**Decision:** with `include_bias`, true plans a bias set for every (gain, offset, binning) of the session's lights, those with bias on file too. False keeps the old answer: only the ones with none.

**Reasoning:** Simple Mode can shoot bias again when some are on file (#1790). Standard Mode could not: the rig left every covered set out of the plan, so the box in its flats dialog was off. This is the same shape as `include_covered_filters`.

**Compatibility:** additive. An older client sends nothing and gets what it got; an older rig ignores the field and leaves covered bias out of the plan.

**Spec ref:** `OpenAstroAra.Server/Services/SqliteCalibrationService.cs` (`BiasToShootAsync`).

**Related:** #1790; test `Bias_on_file_is_shot_again_only_when_asked`.

---

## 2026-12-16 — Skip a whole target: `POST /api/v1/sequences/{id}/skip-target`

**Endpoint(s) or area:** new route `POST /api/v1/sequences/{id}/skip-target`; the `skip_target` guiding-lost action (`safety_policies`, §42.2). No DTO change.

**Decision:**
- `skip-target` ends the target the run is on, every loop of it, as a failed go-to of that target does, and the run goes on with the next entry. The Flats and Calibration blocks (ADR 0010 rule 4) can be skipped the same way. A skipped target takes no After target flats.
- 202 with `OperationAcceptedDto`. 409 `no_target_in_hand` (now the `reason` `no-target-in-hand`: see the 2026-12-25 #1847 entry) when the run is not active, or stands in its own start or end steps, or between two targets.
- A paused run stays paused, before the next entry: skipping moves nothing. The client sends `resume` with `recenter: false` after it when the person asked to go on.
- After a failed meridian flip, `resume` after `skip-target` gets the mount ready for the next target: a park the flip itself made is undone (unpark, tracking on) when the sky is not unsafe, and the next target's own go-to moves the mount. Any other park, or a mount that is not tracking, keeps the run `paused_awaiting_user` with the reason. With no target left the mount stays parked.
- `skip-current` is unchanged: it ends the step in hand (a frame, a wait, an autofocus), so a loop then takes its next frame of the same target.
- The `skip_target` guiding-lost action now ends the whole target. Before, it ended one frame and the run took the next one of the same target, unguided. Outside a target it ends the step in hand, as before.
- The guiding-lost action leaves the Flats and Calibration blocks alone: they need no guiding. Only the person's own `skip-target` ends them.

**Reasoning:** both looks offer "Skip this target", and Standard Mode sent `skip-current`, which cannot leave a target: the frame loop went on.

**Spec ref:** `OpenAstroAra.Server/Endpoints/SequenceEndpoints.cs`, `OpenAstroAra.Server/Services/SequencerService.cs` (`SkipTargetAsync`, `SkipActiveRunsAsync`).

**Related:** #1875 (`GET /sequences/{id}/plan`, which a client reads for the frames per target after a skip); tests `SkipTargetTest`.

---

## 2026-12-15 — #1589 rig night: mount abilities that could not be read are read again

**Endpoint(s) or area:** `GET /api/v1/equipment/telescope` (`capabilities`) and the reason a plan's Set Tracking step gives. No new route, no wire shape change.

**Decision:**
- `capabilities` is no longer fixed for the whole connection. When the read behind it fails (any error other than ASCOM's "not implemented"), or the mount was not answering at that moment, the daemon publishes what it has and reads all of them again on its next good checks, for at most 30 s. A client re-reads them with the rest of the snapshot; it must not cache them per connection.
- An empty `supported_sidereal_rates` still means "the mount did not say". A plan's Set Tracking step now treats it as `trackingrate` does: Sidereal is sent and the mount decides. Another rate is refused with "Ara could not read from the mount which tracking rates it offers" when the read failed, and with "Tracking mode not supported by the mount" when the mount answered without it.
- A Set Tracking step fails when the mount refuses the command. Before, the refusal was only logged and the step passed.
- The gear-change reconcile no longer reads a mount's generic bridge name ("iOptron Telescope") and its model name ("iOptron HAE29C EQ") under one `UniqueID` as two mounts. `equipment_identity` keeps, or takes, the model name; nothing is cleared and no notice is posted. Two different models still mean a change. Mount slot only.

**Reasoning:** on the rig night of 2026-12-15 the mount dropped for 4 s. Ara reconnected while the bridge still answered its old fault, read the abilities once, kept an empty rate list for the session, and the next Set Tracking failed with "not supported" on a mount that had used that rate all evening.

**Spec ref:** `OpenAstroAra.Server/Services/TelescopeService.cs` (`ReadTick`, `CapabilityReads`), `TelescopeService.Mediator.cs` (`PopulateTrackingModes`), `OpenAstroAra.Sequencer/SequenceItem/Telescope/SetTracking.cs`.

**Related:** #1589, #1193, #1362, #1649; tests `TelescopeCapabilityRereadTest`, `EquipmentIdentityReconcilerTest`.

---

## 2026-12-13 — #1589 field report: Take One answers 400 for a setting the camera cannot use; a new device name under the same UniqueID is a gear change

**Endpoint(s) or area:** `POST /api/v1/equipment/camera/exposure` gains a 400. The #1362 gear-change reconcile (the `equipment` inbox notice, `GET /api/v1/profile` `equipment_identity`). No new route, no wire shape change.

**Decision:**
- `POST /api/v1/equipment/camera/exposure` answers 400 `application/problem+json` when the camera service refuses the request as out of range: gain, offset, binning or exposure time. `detail` is the service's reason. Before, the exception passed the endpoint and the client got a 500. This is the same rule as `POST /equipment/filterwheel/installed` for a slot the wheel does not have.
- The gear-change reconcile reads a different device name under the same `UniqueID` as a change, when both names are non-empty (case and spaces ignored). It then does what a new `UniqueID` does: stores the new name, clears the calibrations measured through the old device and posts the gear-change notice.

**Reasoning:** a tester's report on `fix/1589-flip-decisions`, 2026-12-12. A gain out of range gave a 500. A bridge that numbers devices by slot gave a different camera the old camera's `UniqueID`: no notice, and the profile kept the old name.

**Spec ref:** `OpenAstroAra.Server/Endpoints/EquipmentEndpoints.cs` (`StartExposureAsync`), `OpenAstroAra.Server/Services/EquipmentIdentityReconcile.cs` (`Decide`).

**Related:** #1589, #1362, #1450; tests `NoStorageDiskTest.Take_one_with_a_gain_out_of_range_is_a_400_with_the_reason`, `EquipmentIdentityReconcilerTest.Decide_reads_a_new_device_name_under_the_same_id_as_a_swap`.

---

## 2026-12-04 — #1589 meridian flip decisions: "Stop before meridian" is 5, 10, 15, 20 or 30 minutes

**Endpoint(s) or area:** `PUT /api/v1/profile/safety` and the stored profile's `safety_policies.meridian_pause_min` (`GET /api/v1/profile/safety`, profile load, profile select, saved and imported profiles); `POST /api/v1/sequences/{id}/resume` after a failed flip. Plate solving: `GET`/`PUT /api/v1/profile/plate-solve` gain `retry_delay_sec`; centering (`POST /api/v1/platesolve/center`, sequence Center and Center and Rotate) and the post-flip re-center. No new route.

**Decision:**
- `meridian_pause_min` (NINA's `PauseTimeBeforeMeridian`) takes only 5, 10, 15, 20 or 30. 0 (no early stop) is gone.
- `PUT /api/v1/profile/safety` answers 400 `application/problem+json` for any other value, before the store sees the record, and writes and publishes nothing. The clearance-limit check runs first.
- A stored value off the list snaps up to the next choice wherever a profile is read through the section table: profile load, every whole-section write, a saved or selected multi-profile and an imported share file. Below 5 reads as 5, 7 as 10, 12 as 15, 25 as 30, and anything above 30 as 30. So a client always loads a value the PUT accepts, and a whole-section save from any panel keeps working. The healed value is written back to `profile.json` on the next write.
- Because the pause is never 0, the meridian-pause hold on Resume after a failed flip (the 2026-12-02 entry; `SequencerService.FlipResume.cs`, `MinutesLeftInMeridianPause`) now applies to every profile. Before, a profile with pause 0 never got it.
- New plate-solve key `retry_delay_sec` (integer seconds, default 0): how long a failed solve waits before the next try. It is NINA's `ReattemptDelay` (minutes; the daemon divides by 60). The daemon's default wait is now 0, not NINA's 2 minutes; it was never stored, so no profile changes. The wait is 0 to 600 seconds. A profile without the key reads 0, and a stored value out of range (a hand-edited file or an imported share) reads as 0 or 600. `PUT /api/v1/profile/plate-solve` answers 400 `application/problem+json` for a value below 0 or above 600 and stores nothing; a PUT without the key (an app older than it) keeps the stored wait. `GET` always serves a number. `max_iterations` keeps its key; it is the number of solve tries per centering pass (the app now calls it "Solve tries").
- Centering and plate solving now follow `use_blind_fallback` (the centre, the Center and Rotate rotation solve, `POST /api/v1/platesolve/solve` and the center-after-drift solve). Before, a hinted solve there always fell back to a blind solve. A solve with no hint is still a blind solve.
- Post-flip re-center with flip safety on: one centre with 5 solve tries back to back (the wait between them is `retry_delay_sec`). A solve more than 2° from the target stops it at once, before any sync or slew. Either failure (5 failed tries, or a solve more than 2° off) fails the flip: safe rest, a Critical notification that names the offset when there is one, and the run pauses. It replaces up to 3 centres with the 2° check made after each one (by then centering had already synced to the solve). With flip safety off the re-center is unchanged.
- `tracking_lost` `reason_text` (and the "Mount stopped tracking: run paused" notification) for a stop near the meridian now names "Stop before meridian". With auto flip on, a stop from (pause + 60) minutes east of the meridian up to Ara's latest flip time past it says the mount stopped on its own before Ara paused for the flip, and to set "Stop before meridian" longer or the mount's own meridian limit later. When no choice could reach the stop (a stop more than 30 minutes east, the largest choice, or a pause already at 30) it names only the mount's limit. This holds whether or not Ara tried to turn tracking back on; the tries themselves are unchanged. Other positions keep their text, and the old "set it N° or more past the meridian" sentence is gone. No wire shape changes.

**Reasoning:** owner decisions 2026-12-04. Plate solving: Ara should not waste time when it is not needed, so a failed solve is tried again at once; a user who wants a wait can set one. After a flip, 5 tries then alert and pause, and a solve more than 2° off alerts and pauses at once. Meridian pause: a flip that always works beats about 5 minutes of imaging. With the pause, Ara stops tracking before the meridian, so a mount whose own meridian limit sits near 0° never stops on its own first. This is a deliberate break from NINA, which allows 0. NINA's own trigger code keeps its `!= 0` branches and its 0 default in `MeridianFlipSettings`; only the profile layer limits the value.

**Spec ref:** `OpenAstroAra.Server/Services/MeridianPause.cs` (`Choices`, `IsAllowed`, `Snap`), `Services/ProfileSections.cs` (`HealSafetyPolicies`, `HealPlateSolve`), `Endpoints/ProfileEndpoints.cs` (`MeridianPauseRangeError`, `RetryDelayRangeError`), `Services/StoreBackedProfileService.cs` (`ApplyPlateSolve`), `Services/CenteringService.cs` and `ICenteringService.cs` (`CenterOptions`), `Services/PlateSolveService.cs` (`Solve`), `OpenAstroAra.PlateSolving/CenteringSolver.cs` (`MaxSolveOffsetDeg`, `OffsetRefused`), `Services/MeridianFlipExecutor.cs` (`Recenter`), `Services/FaultReactionService.cs` (`TrackingStopText`); client `lib/state/settings/safety_policies_state.dart` (`kMeridianPauseChoices`, `meridianPauseOptions`), `lib/screens/settings/panels/safety_policies_panel.dart`, `lib/screens/simple/simple_device_windows.dart`.

**Related:** #1589; the 2026-12-02 Resume entry; tests `MeridianPauseChoicesTest`, `DaemonProfileWriteEventTest` (`A_safety_PUT_with_a_meridian_pause_off_the_list_answers_400_and_writes_nothing`), `PlateSolveRetryDelayTest`, `CenteringSolverOffsetBoundTest`, `CenteringServiceTest`, `PlateSolveServiceTest`, `MeridianFlipExecutorTest`, `FaultReactionServiceTest`, client `safety_policies_panel_test.dart`, `simple_mount_window_test.dart`, `imaging_plate_solve_panel_test.dart`, `profile_api_plate_solve_codec_test.dart`.

---

## 2026-12-03 — reason_code `tracking_lost`: a mount that stops tracking holds the run awaiting the user and sounds the client safety alarm

**Endpoint(s) or area:** `GET /api/v1/sequences/{id}/state` and every WS `sequence.*` frame (`reason_code`, `reason_text`); WS `equipment.fault_action_taken` for a telescope `tracking_lost`; `POST /api/v1/sequences/{id}/resume`.

**Decision:** when the mount stops tracking during a run and no Ara command explains it (§42.2 watch), and the profile's `on_tracking_lost` ends in a pause (`reenable_then_pause`, `pause`):
- Only runs that still need tracking are touched: a LIGHT frame is in flight, not yet taken, or inside a loop still running. A darks, bias or flats run, or no run, gets a notification only (`notify_only`); nothing is paused or held and tracking is left off.
- Those runs are paused at once and the light in progress is stopped (not saved, taken again on Resume), as a guided link loss does (#2169).
- A Tracking read that throws (a link blip) is not counted as off, and the episode waits for one more fresh read (up to 10 s while reads fail) before it acts: tracking that reads on again resumes the paused runs (`recovered`, `attempts` 0).
- Ara turns tracking back on only when the mount stopped more than 2 minutes of hour angle east of the meridian, and counts it back only after 2 fresh tracking reads after the write's 10 s grace window. At, near or past the meridian, or with the position unknown, it does not turn tracking on. The tries stop when the user takes the mount over (any other mount command, the mount reads parked, or the user resumed or stopped the paused runs): `released` (stored as `released:user_command`), the runs stay paused.
- Otherwise (or when every try fails) every run that needs tracking and is Running or paused by the daemon (another reaction's pause too) is held in the existing `PausedAwaitingUser` state with `reason_code` `tracking_lost` and a plain `reason_text` (why, and what to do). The reason is set before the `sequence.paused` frame that lands the hold. The §58.12 unattended-shutdown clock starts, as for a failed flip.
- The user's Resume of that hold turns mount tracking on before the run goes on, and clears the reason. A Resume after a tracking hold, or of a run that needs tracking (a LIGHT frame ahead), re-arms the tracking watch, so a mount still stopped holds the run again, and a mount that tracks again clears the fault: the hub sends `equipment.fault_action_taken` `recovered` with `source` `device_reads` (the existing degraded-recovery shape), so the mount chip clears.
- With the #1589 flip work: `tracking_lost` wins over `meridian` and `meridian_refused` until the user's Resume (a flip that reports while the hold waits for its pause boundary leaves it). A Resume on a run a failed flip left at rest clears `tracking_lost` and goes the flip's way (unpark and go-to back to the target, whose go-to turns tracking on; no tracking-on write at the park position or past the meridian). The tracking watch is re-armed when that go-to starts; a Resume the flip check keeps paused re-arms nothing.
- A run the user paused (or one already waiting for the user) is not held; the notification says the mount stopped while the run was paused and is checked again on Resume.
- `equipment.fault_action_taken` keeps its shape: `recovered` now means confirmed by fresh reads; past the meridian the episode goes `sequence_paused` then `gave_up` (terminal `pause_sequence`) with no `reconnecting` step. A notification (category Equipment, Error) "Mount stopped tracking: run paused" carries the same text.
- `reenable_then_abort_park` and `abort_park` keep their terminal when a run needs tracking (a LIGHT frame ahead); only the re-enable tries are skipped at or past the meridian. With no run, or only a darks, bias or flats run, every policy only notifies (`notify_only`): nothing is aborted or parked, and tracking stays off. `notify_only` is unchanged. The `gave_up` payload's `attempts` counts the re-enable tries made (0 when none was tried).

The client's safety alarm (§35.5) rings on `sequence.paused` with `reason_code` `tracking_lost`, with `reason_text` as its reason, and stops on that run's `sequence.resumed`, `stopped`, `aborted`, `complete` or `failed` (not on `safety.safe`). No new routes, events or keys (ADR 0009 rule 1, ADR 0015); an older client shows "Paused · <text>" but does not ring.

**Reasoning:** on the rig (2026-12-03) an iOptron stopped tracking at its own meridian limit, set about 0° past, before Ara's flip time. The re-enable read back `true` from AlpacaBridge's 2 s post-write echo and resumed the run, and the watch stayed latched, so the run imaged a still mount for 1.5 h with no alarm. NINA has no tracking-loss reaction and its flip trigger skips a mount that is not tracking; Ara keeps that trigger line and reacts in the watch instead, on purpose ("Ara always does the right thing").

A start-time warning ("the mount's limit is before Ara's flip") is not possible over Alpaca: AlpacaBridge does not read or set the iOptron meridian treatment (`:GMT#`/`:SMT#`, AB #763). It would need a read-only AlpacaBridge Action (for example `meridian_treatment`, returning behaviour and degrees past) for Ara to compare at Start.

**Spec ref:** `Services/FaultReactionService.cs` (`RunTrackingEpisodeAsync`, `RecheckTrackingStopAsync`, `UserTookOverTrackingAsync`, `TrackingStopText`), `Services/MountTrackingWatch.cs` (`ConfirmedOnTicks`, `ConfirmedOffTicks`, `CommandGeneration`, `Rearm`, `NoteStopCommanded`), `Services/SequencerService.cs` (`HoldRunsForUserAsync`, `RunsNeedingTrackingAsync`, `NeedsTracking`, `PauseRunsAsync`, `ResumeAsync`, `TrackingLostReasonCode`), `Services/TelescopeService.Mediator.cs` (`TrackingStopPosition`); client `lib/state/alarm/safety_alarm_state.dart`.

**Related:** §42.2, §42.3, §35.5, §58.12, #2169; tests `FaultReactionServiceTest`, `SequencerServiceTest` (`HoldRunsForUserAsync_*`, `Resume_after_a_tracking_hold_*`, `PauseRunsAsync_*`), `SequencerTrackingNeedTest`, `StateChannelFaultWatchTest`, `TelescopeTrackingStopTest`, client `safety_alarm_state_test.dart`.

---

## 2026-11-20 — A profile section PUT must send `If-Match`: 428 without it (#1807 slice 4)

**Endpoint(s) or area:** the PUT of the 24 client-writable profile sections under `/api/v1/profile/` (the routes of the 2026-11-14 entry). Not their GETs, and not the POSTs that write a section by a route of their own (`/profile/safety/first-flip/rearm` and `/confirm`), which still take no `If-Match`.

**Decision:** a section PUT with no `If-Match`, or an empty one, answers `428 Precondition Required` as problem details (`application/problem+json`, title `Precondition Required`, `detail` naming the section). Nothing is written and no `profile.updated` goes out. `*` and the current tag pass as before; any other tag stays a 412. The OpenAPI document marks the `If-Match` parameter required, with a description, and each of the 24 PUTs declares the 428 next to the 412. A profile share import (`POST /api/v1/profiles/share-import` and `/commit`) and a backup restore (`POST /api/v1/backup/restore-zip`) write whole profiles, not section PUTs, so they are not affected.

**Reasoning:** every client write path now loads the section and sends its tag (the settings panels and Simple Mode through the section module; the setup wizard, the offline replay and the saved-targets sync since this slice), so a write without one comes only from a client older than this check or a writer that never saw the copy it would replace (ADR 0015 rule 5). 428 is the status RFC 6585 gives a request the server requires to be conditional, and it keeps "you sent no version" apart from "your version is stale" (412). Breaking: a client built before this release gets 428 on its wizard, offline replay and saved-targets writes; the app and the rig are updated together.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1profile~1site/put` (and the other 23 section PUTs); `Endpoints/ProfileEndpoints.cs` (`WithSection`, `CheckSectionVersion`); `Program.cs` (the `If-Match` parameter).

**Related:** #1807; ADR 0015 rule 5; tests `ProfileSectionVersionTest`, `DaemonProfileWriteEventTest.A_route_write_with_no_IfMatch_is_refused_and_publishes_nothing`.

---

## 2026-11-16 — #1952 the instantiate 422 is problem details: `POST /sequences/templates/{name}/instantiate`

**Endpoint(s) or area:** `POST /api/v1/sequences/templates/{name}/instantiate`

**Decision:** supersedes the 422 shape in the 2026-11-15 #1859 entry. A body that fails the schema check answers 422 problem details (`application/problem+json`, title `Template body refused`, `detail` = the validator's reason). Only `TemplateBodyRefusedException` maps to 422; no other `ArgumentException` does. Nothing is created. An unknown name stays a 404.

**Reasoning:** the body now matches the route's `ProducesProblem(422)` and the committed `openapi.yaml`, which already described problem details. The create and PATCH routes still answer `{error}`; that is not changed here.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1sequences~1templates~1{name}~1instantiate`

**Related:** #1952, #1859

---

## 2026-11-15 — #1859 a template that fails the schema check answers 422: `POST /sequences/templates/{name}/instantiate`

**Endpoint(s) or area:** `POST /api/v1/sequences/templates/{name}/instantiate`

**Decision:** after the `{{token}}` substitution the body is checked with `SequenceSchemaValidator` (`requireCapturableInstruction: false`) before it is stored. A body that fails answers `422 {error}` with the validator's reason, and no sequence is created. An unknown template stays a 404.

**Reasoning:** the create route already refuses a body that fails the schema check with the same 422 (ADR 0018); instantiate stored whatever a disk template held, so a bad template became a stored sequence the engine could not load. The same status and `{error}` shape keeps one client error path. The capturable-instruction level stays off because a template may be a skeleton the user completes.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1sequences~1templates~1{name}~1instantiate`

**Related:** #1859

---

## 2026-11-14 — A version on every profile section: `ETag` and `If-Match` on the 24 section routes (#1807)

**Endpoint(s) or area:** the GET and PUT of the 24 client-writable profile sections under `/api/v1/profile/` (imaging-defaults, storage, notifications, site, custom-horizon, saved-targets, filenames, safety, autofocus, polar-align, unguided, guider-advanced, plate-solve, diagnostics-mode, phd2, optics, camera-electronics, filter-set, filter-wheel/labels, filter-wheel/policy, cooling-fan, dome, equipment-connection, stretch-defaults). Not the six sections only the daemon writes.

**Decision:** a 2xx GET or PUT answers a strong `ETag`, the SHA-256 of the stored section's JSON. A PUT may send `If-Match`: `*` or the tag it loaded passes; any other tag is a 412 problem, nothing is written and no `profile.updated` goes out. A PUT with no `If-Match` was accepted until slice 4 made it required; since then it answers 428 (entry of 2026-11-20). `PUT /profile/storage` moves onto the same check, so its tags change once (the hash now comes from the serializer context, not the reflection one) and its 400 rules are unchanged.

**Reasoning:** two clients or panels saving a whole section over each other silently drop the other's edit (ADR 0015). A tag of the stored content, not a write counter, gives equal content an equal tag. A write by the daemon itself moves the tag too; it publishes `profile.updated` like a route write (#1807 slice B, entry of 2026-11-20), so a client holding the section reloads it before its next save. A live-sync load (#1644) throws away open edits, so a 412 comes only when the event was missed.

**Spec ref:** `Endpoints/ProfileEndpoints.cs` (`WithSection`, `CheckSectionVersion`), `Services/ProfileSections.cs` (`ProfileSection.Read`), `Program.cs` (the `If-Match` parameter).

**Related:** #1807; ADR 0015; test `ProfileSectionVersionTest`.

---

## 2026-11-14 — #1875 the daemon serves the queued plan: `GET /sequences/{id}/plan`

**Endpoint(s) or area:** `GET /api/v1/sequences/{id}/plan` (`SequencePlanDto`, `SequencePlanTargetDto`, `SequencePlanRowDto`); `SequenceRunStateDto.plan_frames_done` and `.current_block_name`; the same two keys on the `sequence.progress` WebSocket payload.

**Decision:** the queued plan is read off the rig, so any client rebuilds Simple Mode's queue instead of relying on the client that queued it. The route returns `{sequence_id, run_id?, targets[]}`; each target is `{name, calibration, ra_deg?, dec_deg?, gain?, flats, dawn_provider?, rows[]}` and each row `{filter_name?, exposure_seconds?, frames_total, frames_done}`. Entries are the child containers of the body's top, in queue order; the root children named `Flats` and `Calibration` are entries with `calibration: true` and no position. A row is a loop container (its `LoopCondition.Iterations` is `frames_total`, its `CompletedIterations` clamped to that is `frames_done`; a negative count reads 0) or, in a calibration entry, a flat set (`FrameCount`, done once finished); its filter is the last `SwitchFilter` before it. `ra_deg`/`dec_deg` are J2000 degrees from the block's horizon condition (else a DSO container's target); an unset position is null. `gain` is the first light exposure's gain, null for the profile default (-1). `flats` is `none`, `after_target` (a flat set in the block) or `end_of_night`: the block holds an `Annotation` whose text is exactly `Flats: end of night`, the one place the rig records that choice. `dawn_provider` is the NINA `$type` of the block's `TimeCondition` provider. While a run holds a tree the route reads it (live edits show); an ended run still retained (completed, stopped or failed) serves the counts it left only while the stored body is unchanged since the run released its tree; else it reads the stored body (an edit after the run shows), so a queue that has not started is served too. An unknown sequence is a 404 problem. `plan_frames_done` is the sum of every served row's `frames_done`; `current_block_name` is the entry whose block holds the running leaf, null when none does (the run's own start and end steps), and unlike `current_target_name` it names a target-less block. A client re-reads the plan when either changes.

**Reasoning:** the session's frame count (`frames_captured`) says nothing about one loop's count (rig night 2026-11-13: a loop read 0/240 while the session had filed 16). The plan is a read-only view like `SequenceRunStateDto`, never a sequence format (ADR 0018): NINA's JSON stays the only one, and the marker is an ordinary NINA item. Two scalars on the existing progress frame need no new event.

**Spec ref:** `Services/SequencePlanBuilder.cs`, `Services/SequencerService.cs` (`GetPlanAsync`, `RunState.PlanSnapshot`), `Endpoints/SequenceEndpoints.cs`.

**Related:** #1875 slice 1; tests `SequencePlanTest`, `SequencerServiceTest.Progress_frames_carry_the_plans_own_count_and_the_block_it_runs`.

---

## 2026-11-12 — #1757 the dark and bias library belongs to one camera

**Endpoint(s) or area:** the `frames` catalog (`camera_name`, `camera_id`; `FrameDto.camera_name`, `FrameDto.camera_id`); `GET /api/v1/calibration/dark-library/status?camera=` (`DarkLibraryStateDto.camera`); `DarkLibraryEntryDto.camera`, `BiasLibraryEntryDto.camera` (also on `GET /calibration/dark-library/list`); `CalibrationSessionDto.camera`; the session coverage flags and the matching-flats generator.

**Decision:** every frame Ara captures records the main camera that took it: `camera_name`, the selected device's name (the value the FITS `INSTRUME` header is written from), and `camera_id`, the driver's unique id. Rows from before the columns, and foreign frames the drive scan catalogues, stay NULL. Dark and bias library groups add the camera to their key and carry it as `camera`; a group's `id` hashes the camera too, except for a NULL-camera group, which keeps its old id. `dark-library/status` lists one camera's library: the `camera` query, else the connected main camera; `camera` on the response says which. With no camera asked and none connected it lists every group (`camera: null`). A build's progress counts the same frames. A session's darks, bias and flats coverage, and what the generator shoots, count only calibration frames whose camera matches the lights'. `CalibrationSessionDto.camera` is the camera most of the session's lights were taken with, null when none recorded one. Matching uses the name.

**Legacy rule:** a NULL camera on either side matches any camera. Library groups with `camera: null` appear in every camera's status, as the flag that they predate the camera record, and they keep covering lights, so an existing library is not lost. NULL-camera lights are covered by any camera's frames.

**Reasoning:** darks and bias are a property of one sensor; a second camera's library silently "covering" lights would skip frames the user needs. Treating legacy frames as foreign would throw away every library built before this change, which costs a cloudy night to rebuild; the null `camera` lets the client label them. The name is the match key because it is what the user sees and what the FITS header carries; `camera_id` is stored for telling apart two cameras of the same model later.

**Spec ref:** `Services/SqliteAraDatabase.cs` (camera columns), `Services/CameraService.cs` (`RegisterFrameAsync`), `Services/SqliteDarkLibraryService.cs` (`GetStatusAsync`), `Services/SqliteCalibrationService.cs` (`SameCamera`, `ModalCamerasAsync`, flat coverage).

**Related:** #1757; tests `FramesSchemaWideningTest`, `AlbumFrameFieldsTest`, `SqliteDarkLibraryServiceTest`, `SqliteCalibrationServiceTest`.

---

## 2026-11-11 — #1786 Verify Position's 409 names its cause

**Endpoint(s) or area:** `POST /api/v1/platesolve/verify-position` (409).

**Decision:** the 409 problem details carry a stable `reason`: `no-camera` (nothing connected to look with, or the device was lost mid-exposure), `camera-busy` (another exposure holds the camera; the sentence says to try again once it has read out) or `gate-stuck` (the capture gate's wait expired; only a daemon restart clears it). `detail` is unchanged. The 422 causes carry no reason.

**Reasoning:** the three causes need three different actions (open Camera settings, wait and Check again, restart the daemon), and a client cannot tell them apart reliably from the sentence. A client that sees a 409 without a `reason` (an older daemon) treats it as `no-camera`.

**Spec ref:** `Endpoints/PlateSolveEndpoints.cs` (`VerifyPositionAsync`); `openapi.yaml` (`VerifyMountPosition`). Tests `VerifyPositionServiceTest`.

---

## 2026-11-11 — #1649/#1650 a leased MoveAxis, the mount's tracking rate, and the solve's angle in Verify Position

**Endpoint(s) or area:** `POST /api/v1/equipment/telescope/moveaxis` (optional `lease_ms`); new `POST /api/v1/equipment/telescope/trackingrate`; `GET /api/v1/equipment/telescope` (`runtime.tracking_rate`); `POST /api/v1/platesolve/verify-position` (`position_angle_degrees`, `rotator_synced_degrees`, and a rotator sync).

**Decision:**
- `moveaxis` takes an optional `lease_ms`, clamped to 250–5000. A non-zero rate with a lease starts or renews a deadline for that axis. When the deadline passes with no renewal, the daemon sends MoveAxis with rate 0 for that axis and logs it. A rate-0 request, a request without `lease_ms`, AbortSlew, a GoTo, a park, a Find Home and a disconnect end the deadline; the stop that then goes out, and what is owed when the mount does not take it, is in the 2026-12-15 entry (#2067). A request without `lease_ms` behaves as before. Validation and the 400/409 refusals are unchanged.
- (2026-12-16) A leased move that repeats the same rate within a lease of the last one, or of the mount's answer to it, belongs to the press that began it. When the mount was stopped after that press began (Emergency Stop, Stop Mount, a park or Find Home, from any device), or the daemon stopped the press's motor because a GoTo went out or the mount was disconnected, the repeat is a 409 and the motor does not start again. A repeat that is refused is no command: a stop that is owed to the axis stays owed. A rate-0 request, another rate, or a lease with no repeat ends the press; the next move is a new press, which goes out also while an older stop is owed, and replaces it.
- `trackingrate` takes `{ "rate": "Sidereal" | "Lunar" | "Solar" | "King" }` in any case. Any other value is a 400 before the driver. Not connected, or a rate missing from the capability's `supported_sidereal_rates` (when that list is not empty), is a 409 with the daemon's sentence. It sets ASCOM `TrackingRate` only: tracking on/off is unchanged. `runtime.tracking_rate` reports the current rate by the same name, null when the mount can't say.
- `verify-position` returns the solve's `position_angle_degrees` (null when the solve failed). On a good solve it syncs a connected, still rotator to that angle, as Center and Rotate does, and reports the angle in `rotator_synced_degrees` (null when no rotator was synced). The mount is still never synced or moved.

**Reasoning:** Simple Mode's direction pad must stop the mount when the link drops mid-press (a sleeping iPad, lost Wi-Fi): only the rig can do that. The tracking rate had no REST surface; only a plan's Set Tracking step reached it. Syncing the rotator moves nothing and keeps its sky angle honest, whereas a mount sync stays a deliberate user action (Sync after Check).

**Spec ref:** `Services/MoveAxisLease.cs`; `Services/TelescopeService.cs` (`MoveAxisAsync`, `CheckLeases`, `SetTrackingRateAsync`, `ReadRuntime`); `Endpoints/EquipmentEndpoints.cs` (`MoveAxisAsync`, `SetTrackingRateAsync`); `Services/VerifyPositionService.cs` (`SyncRotator`, `Describe`). Tests `TelescopeMoveAxisLeaseTest`, `TelescopeTrackingRateTest`, `VerifyPositionServiceTest`.

---

## 2026-11-11 — #1765 a copy marker names its drive, and an erase through ARA voids it

**Endpoint(s) or area:** `GET /api/v1/storage/contents` (`frames_not_copied`); `POST /api/v1/storage/configure` with `format: true`; the `.ara-last-copy` marker the disk-to-disk copy leaves on the store.

**Decision:** the marker's content is the filesystem UUID of the drive that received the copy; its modification time still dates the copy. Before an erase starts, `POST /storage/configure` with `format: true` appends the drive's UUID and the time to `{profileDir}/erased-drives.log`; when that write fails, the erase is refused with 500 and the drive is not touched. `frames_not_copied` treats a marker as valid only when it names a drive and that drive has no erase logged at or after the marker's time. A missing, unreadable or empty marker (the format before this entry) counts every frame as not copied; so does a log that cannot be read. The response shape is unchanged.

**Reasoning:** the 2026-11-10 entry promised a count that may over-report and never under-reports, and a marker that outlived the drive it vouched for broke that promise. The log lives on the rig, not on a drive, so it also voids markers on stores that were unplugged during the erase. It is written before the wipe so a format that fails partway still counts. Not covered: a target drive lost, or erased or changed outside ARA; the marker cannot see that. Content tracking was decided against (#1764 item 6).

**Spec ref:** `Services/StorageEraseLog.cs`; `Services/StorageCopyService.cs` (`CopiedUntil`, `MarkCopied`); `Endpoints/SystemEndpoints.cs` (`GetStorageContents`, `ConfigureStorageDevice`).

---

## 2026-11-11 — Calibration sessions say which one holds Take One frames: `manual_capture`

**Endpoint(s) or area:** `GET /api/v1/calibration/sessions` and `GET /api/v1/calibration/sessions/{id}` (`CalibrationSessionDto.manual_capture`).

**Decision:** `manual_capture` is true when every light in the session has the target `Manual capture` (`CameraService.ManualCaptureTarget`), the shared session Preview's Take One files its frames into; false for a plan's session and for a session that mixes both. Nothing else changes: the session is still listed and calibrated like any other.

**Reasoning:** the bucket was indistinguishable from a plan session, so a client could not label or set it apart. The flag is derived from the lights, the same rows the session header already reads, so no schema change is needed.

**Spec ref:** `Services/SqliteCalibrationService.cs` (`ManualCaptureColumn`), `Services/CameraService.cs` (`ManualCaptureTarget`).

**Related:** tests `SqliteCalibrationServiceTest.A_session_is_marked_manual_capture_only_when_every_light_is_a_manual_capture`.

---

## 2026-11-11 — #1675 calibrate per-filter focus offsets: `/equipment/filterwheel/offsets/*`

**Endpoint(s) or area:** new `POST /api/v1/equipment/filterwheel/offsets/calibrate`, `GET …/offsets/calibration`, `POST …/offsets/calibration/cancel`, `…/save`, `…/discard`; `POST /api/v1/equipment/focuser/autofocus`, `POST /api/v1/bahtinov-focus/start` and `POST /api/v1/equipment/guider/focus/start` gain a 409.

**Decision:** `calibrate {positions?: int[]}` → 202 + `BatchJobDto` (job type `filter_offset_calibration`, one step per autofocus). Without `positions` the daemon picks every named slot whose name does not contain "dark". The reference is the slot named like the profile's `autofocus.af_filter`, else a slot named `L` or `Lum`, else the lowest pick; it is always measured. 400 for a slot the wheel does not have. 409 Problem `title: offset_calibration_refused` with the reason in `detail` (now a declared `reason` for each: see the 2026-12-25 #1847 entry) when: another calibration, an autofocus run, the Bahtinov readout or guide-camera focus is running; anything on Rig Occupancy holds the main camera or the focuser (a sequence that is not terminal, polar alignment, centering; the detail names it, e.g. "a sequence is running"); the camera, focuser or filter wheel is not connected (named); the wheel is the manual one; the focuser is relative; no filter besides the reference is picked. The job autofocuses the reference, each other pick in slot order, then the reference again; each autofocus is a normal run record with `trigger: "offset calibration"` and its filter. `calibration` → `FilterOffsetCalibrationDto { state: running|complete|failed|cancelled, job_id, reference_position, reference_name, reference_first_position, reference_second_position, cfz_steps, drift_checked, drift_warning, current_position, run_index, run_count, reason, filters[] }`, a filter `{ position, name, status: pending|measured|failed|skipped, best_position, offset, r_squared, previous_offset, failure_reason }`; 404 when there is none. `offset` = best position − the mean of the reference positions that measured, rounded; the reference reads 0. When the reference fails both times the run ends `failed` with a reason and no offsets. `drift_warning` is true when the two reference positions differ by more than `cfz_steps`; `drift_checked` is false when the second reference failed or the CFZ is unknown. Once the reference has measured, every ending puts it back in the wheel and moves the focuser to its latest best position. `cancel` 204 while running; `save` writes each `measured` filter's offset into the profile's filter list and into the new profile section `filter_focus_offsets` (`{ offsets: [{ position, offset }] }`, in the profile snapshot, stripped from share files), and clears the results; `discard` clears them; each 409 Problem `title: no_offset_calibration` when there is nothing to act on (now the `reason` `offset-calibration-not-running` or `offset-calibration-no-results`: see the 2026-12-26 #1847 entry). While a calibration runs, including between its autofocus runs, `POST /equipment/focuser/autofocus`, `POST /bahtinov-focus/start` and `POST /equipment/guider/focus/start` return 409 `offset_calibration_refused` (now the `reason` `offset-calibration-active`).

**Reasoning:** the daemon owns the run so a sleeping laptop loses nothing; the results stay until Save or Discard so the user can decide later. `cfz_steps` is twice the half-CFZ step the Classic sweep seeds from (2.2 µm × N² over the focuser's µm per step), so it is null when the focuser does not report µm per step or the optics lack focal length or aperture; the autofocus result carries no CFZ of its own. The profile's filter list is the one a filter change applies offsets from (#1667), but it is held in memory and rebuilt from the wheel on connect, so the saved offsets also live in `filter_focus_offsets`: on connect a saved offset wins over the driver's for its slot (a slot without one keeps the driver's), and `GET /equipment/filterwheel` `slots[].focus_offset` reports that effective offset on every read, for a motorised wheel too. The manual wheel already reads its offsets from the profile's filter list.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1filterwheel~1offsets~1calibrate`; `Services/FilterOffsetCalibrationService.cs`; `Endpoints/EquipmentEndpoints.cs` (`MapOffsetCalibration`, `RunAutofocus`).

**Related:** #1675, #1667; tests `FilterOffsetCalibrationEndpointsTest`, `FilterFocusOffsetsStoreTest`, `CompositionRootSmokeTest.Offset_calibration_resolves_from_the_composition_root`.

---

## 2026-11-22 — #2172 Pause stops the exposure in progress; "Pause after this frame" is a body flag

**Endpoint(s) or area:** `POST /api/v1/sequences/{id}/pause` gains an optional body `SequencePauseRequestDto { after_frame }`.

**Decision:** with no body (or `after_frame` null or false) Pause stops the exposure in progress at once, whatever its type (light, dark, bias, or a one-off flat or dark from an exposure item). The camera exposure is aborted, the frame is not saved or counted, and on Resume the run takes it again from the same place in the plan (the §38.10 re-center rules are unchanged). `{"after_frame": true}` keeps the old behaviour: the exposure in progress finishes and is filed, then the run pauses. A flat set (`FlatPanelFlats`, `SkyFlats`) and a meridian flip still finish first either way. Stop after frame (#1557) still files its frame. A Pause now sent while a Stop after frame is waiting replaces it: the run holds Paused instead of ending. Pause never touches the guider, so guiding keeps running while paused. The daemon's own pauses are unchanged: the safety pause lets every frame finish, and the guiding-lost pauses (#2169) stop only a light. No new routes (ADR 0009 rule 1); the body copies `/resume`'s optional body.

**Reasoning:** on the rig (2026-11-21) Pause during a 299 s light left the camera imaging for up to 5 minutes, which reads as a Pause that did nothing. NINA's stop-now (sequencer Stop) aborts the exposure in progress of any type, saves nothing and starts again at that item; Pause now follows it. Compatibility: an older daemon ignores the body and pauses after the frame, so "Pause after this frame" still keeps its frame there, and a plain Pause on an older daemon also waits for the frame until the daemon is updated. An older client on a newer daemon pauses at once.

This replaces the "A frame in progress (an exposure item) ... still finish first" part of the 2026-11-11 entry below for a person's Pause.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1sequences~1{id}~1pause`; `OpenAstroAra.Sequencer/Utility/PauseGate.cs` (`FrameInterrupt`, `ExposureInterruptToken`), `Container/ExecutionStrategy/SequentialStrategy.cs`, `Services/SequencerService.cs` (`PauseAsync`, `StopAfterFrameAsync`), `Contracts/SequenceDtos.cs` (`SequencePauseRequestDto`).

**Related:** #2172, #2169, #1557; tests `SequencerServiceTest` (`A_user_pause_stops_the_frame_in_progress_and_resume_takes_it_again`, `Pause_after_frame_lets_the_frame_finish_then_pauses`, `A_pause_now_overrides_a_pending_stop_after_frame_and_holds_the_run`), `PauseInterruptsPlanWorkTest`, `SequencePauseEndpointTest`.

---

## 2026-11-11 — A pause stops the plan's work in progress

**Endpoint(s) or area:** `POST /api/v1/sequences/{id}/pause`, and the daemon's own safety pause.

**Decision:** a pause now stops what the plan has in progress, not only what comes next: an instruction (a wait, a slew, centring, cooling, an autofocus instruction) or a trigger (autofocus, dither) in progress is cancelled, the run suspends, and on Resume that instruction runs again and the triggers are asked again. A frame in progress (an exposure item), a flat set (`FlatPanelFlats`, `SkyFlats`, which take their frames inside one instruction) and a meridian flip still finish first. An instruction's own wait for the user (a prompt) does not interrupt anything. The response and the `sequence.paused` event are unchanged; `Paused` is still reported only once the run has suspended.

**Reasoning:** with NINA's semantics (the current instruction always finishes) a paused plan kept focusing for minutes, which reads as a pause that did nothing (user, 2026-11-11). A frame keeps "Pause after this frame"; a flip is never cut short with the mount mid-move. (A person's Pause stops the frame since #2172, 2026-11-22, above.)

**Spec ref:** `OpenAstroAra.Sequencer/Utility/PauseGate.cs` (`InterruptToken`), `Container/ExecutionStrategy/SequentialStrategy.cs`, `Trigger/SequenceTrigger.cs` (`RunsThroughPause`), `Trigger/MeridianFlip/MeridianFlipTrigger.cs`.

**Related:** #1724, #1747; tests `PauseInterruptsPlanWorkTest`, `SequencerServiceTest.A_pause_stops_the_wait_in_progress_and_resume_runs_it_again_then_completes`.

---

## 2026-11-11 — #1747 the meridian wait's seconds left; a refused flip has its own reason code

**Endpoint(s) or area:** `GET /api/v1/sequences/{id}/state` and WS `sequence.progress` gain `meridian_wait_seconds_left`; `sequence.progress` also gains `reason_code` and `reason_text` (the wait starts mid-run, and the client re-reads the state only on lifecycle events); `reason_code` gains `meridian_refused`.

**Decision:** `meridian_wait_seconds_left` is the whole seconds left while the run waits out the meridian (rounded up), set only with `reason_code` `meridian`, null in every other case, and cleared together with the reason. A flip the pre-flip flight check refused now reports `reason_code` `meridian_refused` (it was `meridian`, the same code as the wait). `reason_text` is unchanged for both. Clients treat a run as waiting only when the code is `meridian` and the seconds are present; the code without seconds is an older daemon, shown by its text. Run state stays `running`. No new routes (ADR 0009 rule 1).

**Reasoning:** with one code for both, a client branching on `meridian` showed a refused flip as a countdown. Breaking change for such a client: a refusal no longer reads `meridian`. Standard Mode shows `reason_text` for both and is unaffected.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml` (`SequenceRunStateDto.meridian_wait_seconds_left`); `Services/MeridianFlipExecutor.cs` (`WaitStatus`, `RefusedSource`), `Services/SequencerService.cs` (`SetReason`, `EmitAsync`); test `SequencerServiceTest.Progress_frames_carry_the_meridian_wait_and_clear_it_at_the_flip`.

**Related:** #1596, #1597, #1724; tests `SequencerServiceTest` (`The_meridian_wait_reports_its_seconds_left_until_the_flip_starts_and_not_after_the_run`, `A_refused_flip_reports_meridian_refused_with_no_seconds_left`), `MeridianFlipExecutorTest` (`The_passing_meridian_countdown_carries_its_whole_seconds_left`).

---

## 2026-11-17 — #1769 the OS disk's other partitions: `system_disk_level` and `media_kind` on `GET /api/v1/storage/devices`

**Endpoint(s) or area:** `GET /api/v1/storage/devices` → `StorageDeviceDto` gains `system_disk_level` (`none` | `os_partition` | `os_disk_data`) and `media_kind` (`emmc` | `nvme` | `sd` | `unknown`); `POST /api/v1/storage/configure` with `format: true`.

**Decision:** `os_partition` is a device that carries `/`, `/boot` or `/boot/firmware`, or an ancestor of one (md, LVM, dm-crypt, the physical disk). `os_disk_data` is any other partition on that physical disk. `is_system_disk` stays true for both, so an older client hides exactly what it hides today. `media_kind` is read from sysfs `device/type` (`SD`, `MMC` = eMMC) and lsblk's NVMe transport; anything else, or a failed read, is `unknown`. Both fields are additive; a client that does not know them reads `none` and `unknown`. `POST /storage/configure` with `format: true` on a device of either level answers 422 Problem `title: refused`, `detail: system_disk`, before the erase is noted and before the helper runs. Mount, check and eject on an `os_disk_data` partition are not refused while it is unmounted or mounted at the store; mounted anywhere else (a separate `/var`, `/home` or `/opt`, or the copy path), each answers 422 `title: device_busy`, `detail: mounted_elsewhere`, the code the copy target already uses. The copy target keeps its own check, which accepts a partition that is unmounted or already at the copy path. The root helper refuses every mode on an `os_partition` and the erase of an `os_disk_data` partition.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml` (`StorageDeviceDto`); `Services/StorageDeviceService.cs` (`ParseDevices`, `ProbeMedia`, `RefuseEraseOnOsDiskAsync`), `Endpoints/SystemEndpoints.cs` (`/storage/configure`), `packaging/debian/opt/openastroara/scripts/configure-storage.sh` (`refuse_if_os_partition`, `refuse_if_os_disk`, `refuse_if_os_disk_mounted_elsewhere`).

**Related:** #1769, ADR 0017; tests `StorageOsDiskTest`, `StorageCopyEndpointTest`, `scripts/tests/test_configure_storage_switch.py`.

---

## 2026-11-10 — #1579 what erasing a drive would lose: `GET /api/v1/storage/contents`

**Endpoint(s) or area:** `GET /api/v1/storage/contents?uuid=` → `StorageContentsDto { readable, frames, newest_frame_utc, frames_not_copied }`; the disk-to-disk copy (`POST /api/v1/storage/copy`) now leaves a hidden `.ara-last-copy` marker on the store.

**Decision:** the route reads only a drive that is mounted (the store, or a drive mounted elsewhere); any other drive answers `readable: false`, never `frames: 0`, so the client can say it cannot see the drive instead of claiming it is empty. Frames are the files the capture scan counts as frames (FITS and XISF), walked as the copy walks (hidden entries and symlinks skipped). `frames_not_copied` counts frames modified after the marker; with no marker, every frame. A whole-store copy that finishes with no failed and no conflicting file stamps the marker with the time it listed its files, less 2 s for exFAT's mtime granularity, so a frame saved while the copy runs still counts as not copied. A copy of chosen folders never stamps it. The walk runs off the request thread and stops when the client goes away.

**Reasoning:** the frame database records no drive per frame, so only a walk of a mounted drive can answer; mounting a drive just to look would need a new root helper mode. Stamping at plan time, not at the end, keeps the count on the safe side: it can over-report frames copied another way (a laptop, a folder copy), and it never hides a frame that exists on no other drive. Limit (decided 2026-11-11, #1764 item 6): the count is dated by file time, not content. A frame placed on the store from elsewhere with its original modification time, older than the marker, counts as copied although no copy of it may exist. Frames ARA saves itself are counted correctly. Content tracking (a list of copied files, or hashes) was decided against.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1storage~1contents`; `Services/StorageCopyService.cs` (`ContentsOf`, `Summarize`, `MarkCopied`), `Endpoints/SystemEndpoints.cs` (`GetStorageContents`), `Contracts/StorageCopyDtos.cs` (`StorageContentsDto`).

**Related:** #1579, #1760; tests `StorageCopyServiceTest` (`Contents_count_the_frames_and_date_the_newest`, `A_clean_copy_of_the_whole_store_counts_its_frames_as_copied`, `A_frame_saved_while_the_copy_runs_still_counts_as_not_copied`, `A_copy_of_chosen_folders_leaves_the_store_not_copied`, `A_drive_that_is_not_mounted_cannot_be_read`).

---

## 2026-11-09 — #1597 the next meridian flip in the run status; #1723 clipped stars on the frame histogram

**Endpoint(s) or area:** `GET /api/v1/sequences/{id}/state` and WS `sequence.progress` gain `meridian_flip`; the frame histogram response gains `clipped_stars`.

**Decision:** `meridian_flip` is `{expected_utc, state, target}`, null when no run is active. `state` is `due_at`, `waiting_for_exposure` (due, held until the running item ends), `flipping`, `auto_flip_off` (this run has no flip trigger, or Auto flip is off in the profile) or `none_tonight` (the mount cannot be evaluated, this target already flipped, or the flip falls after the run's estimated end); `expected_utc` is null unless a time applies. It comes from `MeridianFlipTrigger.Forecast`, which shares the trigger's own window maths, including its early fire when the next item would overrun. `clipped_stars` is the count of candidates the detector rejected only for a saturated peak, and is not part of `stars`; a share is `clipped_stars / (stars + clipped_stars)`. No new routes (ADR 0009 rule 1).

**Reasoning:** the preflight forecast is an estimate from transit, not the trigger's time. A clipped-pixel fraction hides a few blown-out cores; a star count does not.

**Spec ref:** `MeridianFlipTrigger.Forecast`, `SequencerService.FlipStatus`, `StarDetector.Measure`, `SqliteFrameRepository.UpdateStarClippingAsync`.

**Related:** #1538, #1724.

---

## 2026-11-09 — #1557 stop after the current frame

**Endpoint(s) or area:** `POST /api/v1/sequences/{id}/stop-after-frame` (202); `stop_after_frame` on `GET …/state` and WS `sequence.progress`.

**Decision:** a new lifecycle op, not a body on `/stop`: an older daemon answers 404 instead of ignoring the body and stopping at once, which would lose the frame. With an exposure running, the run arms the pause gate and ends as Stopped when the gate lands, at the boundary after that exposure. With no exposure running (a slew, a cool-down, a wait, an already-paused run) it stops at once, since no frame would be saved by waiting.

**Reasoning:** the state lives on the daemon, so a sleeping iPad or a dropped link can't lose the request.

**Spec ref:** `SequencerService.StopAfterFrameAsync`, `OnPauseEntered`.

**Related:** #1557.

---

### Template for future entries

```
### YYYY-MM-DD — <short title>

**Endpoint(s) or area:** `POST /api/v1/...`

**Decision:** <what was decided>

**Reasoning:** <why; alternatives considered>

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/...`

**Related:** §X.Y of PORT_PLAYBOOK.md, PR #N
```

### 2026-11-14 — Session Live Stack: `POST/GET /equipment/camera/live-stack…` (#1787)

**Endpoint(s) or area:** `POST /api/v1/equipment/camera/live-stack/start`, `POST …/live-stack/reset`, `POST …/live-stack/stop`, `GET …/live-stack`, `GET …/live-stack/frame`.

**Decision:** a colour stack of the sequencer's saved lights, apart from the Live View stack (own engine, own routes, no shared state). `start` is 202 and idempotent (a stack that already holds lights keeps them); `reset` empties the stack and keeps the switch on, `stop` switches off and empties it; both 204, idempotent. The switch is in memory, off at daemon start, and survives Sessions and a camera disconnect. **Known limit:** on a camera disconnect (or a connect that replaces it) the stack clears and the switch stays on, so a reconnect mid-night resumes stacking; there is no event for it. Only lights saved by the sequencer's background save are fed (never a manual capture, dark, flat or bias). A light restarts the stack when its target name, filter name, catalogue Session or frame size differs from the previous one. A light is stacked only when the camera reports a Bayer pattern and the light was taken at 1×1 binning; otherwise `last_outcome` is `not_colour`. The cap is 12 MP counted on the superpixel grid (width/2 × height/2). One stacker works while one light waits; a third is `skipped_busy` (still saved and catalogued), counted only while the switch is on. A light that does not match the reference is retried turned 180° (a meridian flip) and reads `flipped`. `GET …/live-stack` returns `SessionLiveStackStatusDto { enabled, unsupported, session_id, target_name, filter_name, stack_seq, lights_stacked, lights_unregistered, lights_skipped_busy, rejected_samples, width, height, last_outcome: reference|stacked|flipped|unregistered|wrong_size|too_large|not_colour|skipped_busy|dropped, last_light_at_utc }`. `unsupported` is additive and computed from the camera capabilities only: `no_camera`, `not_colour` or `too_large`, else null. `lights_stacked` counts the reference light; `stack_seq` never goes back. `GET …/live-stack/frame` is the colour stack as `image/jpeg` (≤ 1024 px), headers `Cache-Control: no-store`, `X-Stack-Seq`, `X-Stack-Lights`, 204 until a light is stacked. A camera service without the capability answers 501 `not-implemented`.

**Reasoning:** the stack follows the Session's lights, not Live View's loop, so it needs its own switch and status. The reason a camera cannot stack is decided once on the server from the capabilities, so an offline colour camera never reads as mono.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1camera~1live-stack`; `Endpoints/SessionLiveStackEndpoints.cs`, `Services/CameraService.SessionLiveStack.cs`, `Services/LiveStack/LiveStackEngine.cs` (`AddColour`), `Contracts/SessionLiveStackDtos.cs`.

**Related:** #1787, #1169; tests `CameraServiceSessionLiveStackTest`, `LiveStackEngineColourTest`, `SessionLiveStackEndpointsTest`.

### 2026-11-13 — Storage settings carry an `ETag`; `PUT` honours `If-Match` (#1807)

**Endpoint(s) or area:** `GET /api/v1/profile/storage` and `PUT /api/v1/profile/storage` (`storage` profile section).

**Decision:** `GET` and a successful `PUT` answer with an `ETag` header: a strong tag, the SHA-256 of the stored (normalized) section's JSON, in quotes. Nothing is stored for it; equal content gives an equal tag. `PUT` takes an `If-Match` header. When it is sent and is neither `*` nor the current tag, the answer is `412` Problem and nothing is written; a `412` is a rejected write, so no `profile.updated` is published. When `If-Match` is absent the write was accepted until #1807 slice 4; since then it answers `428` and writes nothing (entry of 2026-11-20). The tag check runs before the existing `400` validation. `POST /api/v1/storage/configure` also writes this section (the new save directory); since #1807 slice B that write publishes `profile.updated { section: "storage" }` like any daemon write of a client section, and the configuring client still loads the section again after a successful configure. The tag compare and the store write are two steps, not one atomic step (`ProfileEndpoints.PutStorageSettings`): two saves that arrive together with the same tag can both pass. That is accepted because one client controls the rig at a time (ADR 0005), so two writes of the same section racing within that window is not a case the daemon has to arbitrate; the tag is there for the common case of a stale copy on a second device.

**Reasoning:** the client saved the Storage section from its own defaults when the load had failed, and saved over a newer copy another device had written. ADR 0015 makes a client load a section from the rig before it saves it and send back the tag of the copy it loaded. A derived hash needs no version column and no migration; a stored version counter was the alternative, and is left for when every section moves.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1profile~1storage`; `OpenAstroAra.Server/Endpoints/ProfileEndpoints.cs` (`GetStorageSettings`, `PutStorageSettings`, `StorageETag`); client `lib/state/settings/loaded_section.dart`, `lib/services/profile_api.dart`.

**Related:** #1807, ADR 0015, ADR 0012, ADR 0005; tests `ProfileStorageEndpointTest`, client `loaded_section_test`, `storage_load_before_save_test`.

---

### 2026-11-13 — Live guide-camera loop: refused while the Guider is busy, and it takes the camera from setup activities (#1809)

**Endpoint(s) or area:** `POST /api/v1/equipment/guider/live/loop` (amends the 2026-10-16 live-view entry).

**Decision:** besides 409 when no guider is connected, `live/loop` answers a plain 409 (the reason in `detail`, e.g. "the guider is guiding — stop guiding before …") while the guider is guiding, calibrating, paused or has lost its star. When polar alignment or guide focus holds the Guide Camera, `live/loop` stops that activity first and then loops; the later request wins. Guiding later takes the camera from the loop without stopping it. `stop`, `select` and `deselect` are unchanged.

**Reasoning:** ADR 0016 puts every hand-over of the Guide Camera in one custody module (`GuideCameraCustody`). Looping under an active guide would break guiding, so it is a state conflict the client can explain (409), not a 500. Stopping the older setup holder matches how polar alignment and guide focus already take the camera from each other.

**Spec ref:** `Services/GuideCameraCustody.cs` (`TakeAsync`), `Services/GuiderLiveService.cs` (`LoopAsync`), `Endpoints/EquipmentEndpoints.cs` (`GuiderLiveResultAsync`).

**Related:** ADR 0016, PR #1879.

---

### 2026-11-11 — The dome follows the mount: `POST /equipment/dome/follow`, `GET/PUT /profile/dome`, and `following` on the dome status (#1689)

**Endpoint(s) or area:** new `POST /api/v1/equipment/dome/follow` (body `{"enabled": bool}`); new `GET` and `PUT /api/v1/profile/dome` (`dome` profile section); `runtime.following` on `GET /api/v1/equipment/dome`.

**Decision:** "follow the mount" is a per-profile setting (`follow_mount` in the `dome` section, so it survives a restart and a profile switch); the follow command writes it and answers `200 {"enabled": <state>}` (not 202: nothing runs in the background that the caller must wait for). Turning it on is refused `409` Problem, with the reason as `detail`, when the dome is not connected, cannot set its azimuth, or the profile has no dome radius. Turning the dome by hand (`slew`, `park`, `findhome`, `abort`, `disconnect`, or a plan's dome steps), an unsafe-weather reaction, an emergency stop, and a geometry that puts the scope outside the dome for the mount's pointing turn `follow_mount` off. The `dome` section holds the geometry the azimuth math reads (`dome_radius_mm`, `scope_position_north_south_mm` / `_east_west_mm` / `_up_down_mm`, `mount_type` = `equatorial` | `fork_on_wedge`, `gem_axis_mm`, `lateral_axis_mm`, `dec_offset_horizontal_mm`), `azimuth_tolerance_degrees`, `synchronize_during_mount_slew` and `dome_sync_timeout_seconds`. `PUT` keeps the stored `follow_mount` whatever the body says, so only the follow command changes it (a client saving geometry with a stale copy cannot turn following back on, or off). `PUT` is refused `422` with a reason for a scope outside the dome radius, a bad mount type, an out-of-range tolerance or timeout, and for a zero radius while following is on. The new endpoint is an action beside `slew` and `park` (the dome's other commands), rather than a field on one of them, because it changes a setting and starts no motion.

**Reasoning:** the follower was a placeholder that reported "not following" and refused to start, so the dome stayed where the user left it while the target moved 15 degrees an hour. The status flag lets Simple Mode say "Following the mount…" when the follower, not the user, is turning the dome (`state: slewing` with `following: true`).

**Spec ref:** `OpenAstroAra.Server/Services/DomeFollower.cs`, `DomeSettingsValidator.cs`, `DomeService.cs` (`SetFollowingAsync`), `Endpoints/EquipmentEndpoints.cs`, `Endpoints/ProfileEndpoints.cs`; client `lib/models/dome_settings.dart`, `lib/screens/simple/simple_device_windows.dart`, `lib/screens/settings/panels/equipment_dome_panel.dart`.

**Related:** #1689; tests `DomeFollowerTest`, client `simple_dome_window_test`, `equipment_dome_panel_test`.

---

### 2026-11-05 — Apply multi-star to a connected guider, and find the guide star (#1592)

**Endpoint(s) or area:** new `POST /api/v1/equipment/guider/multi-star/apply`, new `POST /api/v1/equipment/guider/live/find_star`.

**Decision:** `POST …/multi-star/apply` writes the active profile's `guider_advanced.multi_star_enabled` (null = on) to the connected guider, which means briefly disconnecting and reconnecting the guider's equipment (`set_profile_setup`). No body; 204 on success. 409 when no guider is connected (problem type `https://openastro.net/errors/guider-not-connected`) or when the guider is guiding, calibrating, has lost its star or is paused (a plain 409; stop guiding first), or while a sequence run is active (a plain 409: "A sequence is running; applying multi-star would release the guider's equipment under it. Apply it when the run has ended."); 422 when the guider refuses the setting or its equipment does not reconnect afterwards. `POST …/live/find_star` asks the guider to pick its best star in the current frame; 200 `GuiderLiveLockDto {x, y}` (where it locked, guide pixels, rounded to 0.01); 409 (a plain problem, not the typed one) when no guider is connected; 422 with the guider's reason when there is no image or no usable star. Neither takes a body or an idempotency key.

**Reasoning:** multi-star only reached a guider on its next connect or full push, so toggling it in Guider settings during a session did nothing until a reconnect; and a user who had looped an exposure had no way to ask the guider for its own star pick.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1guider~1multi-star~1apply`, `…~1equipment~1guider~1live~1find_star`; `Endpoints/EquipmentEndpoints.cs` (`ApplyGuiderMultiStarAsync`, `GuiderLiveFindStar`), `Services/GuiderService.ProfilePush.cs`, `Services/GuiderLiveService.cs` (`FindStarAsync`), `Equipment/MyGuider/PHD2/PHD2Guider.AdvancedSettings.cs` (`ApplyMultiStarFromProfileAsync`).

**Related:** #1592.

---

### 2026-11-03 — The guide camera's model and versions: `GET /equipment/driver/guidecamera`

**Endpoint(s) or area:** new `GET /api/v1/equipment/driver/guidecamera` → `DeviceDriverDto`, which gains an optional `name` (the model).

**Decision:** the profile's guide camera, when it is an Alpaca pick (`… [host:port/N]`), is looked up on that server like `/driver/{type}` (name from its management listing). Otherwise the connected guider is asked which camera it has open (`get_current_equipment`); its answer usually carries the same `[host:port/N]`, which is looked up the same way, and else the model alone is answered (the `Alpaca Camera [..] - ` lead and `(driver)` tail dropped). No guider camera known → 404. Declared before `/driver/{type}` so the literal wins.

**Reasoning:** the test rig's profile leaves the guide camera blank while the guider has one open; Simple Mode titles the Guider window with the camera's model, like Camera's.

**Spec ref:** `Endpoints/EquipmentEndpoints.cs` (`GetGuideCameraDriverAsync`), `PHD2Guider.GetConnectedCameraNameAsync`, `IGuiderService.TryGetGuideCameraNameAsync`.

**Related:** tests `DeviceDriverInfoTest`, `GuiderLiveFakeIntegrationTest`.

---

### 2026-11-03 — A device's driver and SDK versions: `GET /equipment/driver/{type}`

**Endpoint(s) or area:** new `GET /api/v1/equipment/driver/{type}` → `DeviceDriverDto { driver_version?, sdk_version?, firmware?, serial_number? }`.

**Decision:** for the selected (remembered) device of `{type}` (a `DeviceType` token; `guider` and unknown types → 400; nothing selected → 404), the driver version is its Alpaca `driverversion`, and the SDK version and firmware come from its server's `/management/v1/configureddevices` entry (`SdkVersion`, `Firmware` and `Config.serialNumber`, which OpenAstro AlpacaBridge adds; null elsewhere). Both reads use the management client's 3 s timeout, in parallel; a silent server answers nulls. ZWO cameras report no firmware.

**Reasoning:** Simple Mode's device windows show the versions support asks for, at their foot.

**Spec ref:** `Endpoints/EquipmentEndpoints.cs` (`GetDeviceDriverAsync`), `Services/AlpacaManagementClient.cs`; client `services/equipment_driver_api.dart`.

**Related:** tests `DeviceDriverInfoTest`.

---

### 2026-11-03 — Every version on the rig: `/server/versions` gains the board, the guider, the Alpaca servers and ASTAP

**Endpoint(s) or area:** `GET /api/v1/server/versions` (`ApiVersionsDto`): new optional `board_model`, `guider_version`, `alpaca_servers`, `astap_version`.

**Decision:** `board_model` is the device tree's model string ("Raspberry Pi 5 Model B Rev 1.1"), null without one. `guider_version` is the connected guider's version from its handshake (`get_version`, else the `Version` event), null while disconnected. `alpaca_servers` is `[{ "host", "port", "server_name"?, "manufacturer"?, "version"? }]`, one entry per distinct host:port among the remembered devices (IP when known, else host name), each asked `GET /management/v1/description` in parallel with the existing 3 s management-client timeout; a server that doesn't answer is listed with nulls. `astap_version` is parsed from the configured solver's `-h` banner ("CLI-2026.09.01"), cached per path, null when the binary is missing or silent. The star database already has its own route (`GET /api/v1/platesolve/database`). All four are optional and additive (v1 protocol-minor rule); older daemons omit them.

**Reasoning:** support asks for every version first; Simple Mode's Settings › Rig and the About panel show them. Alpaca does have a version call for the server itself (`ManufacturerVersion` in the management description), unlike for devices; that is what AlpacaBridge reports.

**Spec ref:** `Services/RigVersions.cs`, `Services/PlaceholderServerStateService.cs`, `Services/AlpacaManagementClient.cs` (`GetDescriptionAsync`), `PHD2Guider.GuiderVersion`.

**Related:** design/briefs/simple-mode-settings.md; tests `RigVersionsTest`.

---

### 2026-11-01 — The guider profile picker: `runtime.profiles` and `phd2_profile_id`

**Endpoint(s) or area:** `GET /api/v1/equipment/guider` — `runtime.profiles` (`GuiderStateDto.Profiles`); `GET/PUT /api/v1/profile/phd2` — `phd2_profile_id` (`Phd2SettingsDto.Phd2ProfileId`).

**Decision:** `runtime.profiles` lists the guider's profiles as `[{ "id": int, "name": string }]`, from its `get_profiles` (an immutable copy the guider swaps in after each refresh, so a status read never sees a half-rebuilt list). It is empty until the guider has listed its profiles, and absent from older daemons; clients treat both as "no profiles to offer". `phd2_profile_id` is the guider profile to select on connect, by that id: `null` (or `0`) means Automatic, the §63.4 guider profile named after the active Ara profile; a positive id is applied to `GuiderSettings.PHD2ProfileId`, which the connect path already honours as the explicit override (select by id). A pinned id the guider no longer lists (the profile was deleted on its side) falls back to Automatic on connect instead of failing the switch every time. The free-text `phd2_profile` field stays on the wire for older profiles and clients but is still not read by anything.

**Reasoning:** the Settings guider page offered a free-text "Profile" field that the daemon stored and never used, so typing a name did nothing. A picker needs the guider's real profile list, and an override needs an id rather than a name, because names are user-editable on the guider side while the id is what `set_profile` takes.

**Spec ref:** `Contracts/EquipmentDtos.cs` (`GuiderStateDto.Profiles`, `GuiderProfileDto`), `Contracts/ProfileDtos.cs` (`Phd2SettingsDto.Phd2ProfileId`), `Services/GuiderService.cs` (`GetAsync`), `Services/StoreBackedProfileService.cs` (`ApplyPhd2`), `Equipment/MyGuider/PHD2/PHD2Guider.cs` (`ProfilesSnapshot`); client `models/guider_status.dart`, `screens/settings/panels/equipment_guider_panel.dart` (`guiderProfileItems`).

**Related:** §63.4, PR #1474.

---

### 2026-10-27 — Guiding Assistant Apply also writes Ara's profile; the Dec guide mode is always pushed (#1448)

**Endpoint(s) or area:** `POST /api/v1/equipment/guider/live/assistant/apply` (same request and `{ applied[] }` answer); `GET/PUT /api/v1/profile/phd2` and `/profile/guider-advanced` now change after an Apply; every guider push (`POST /equipment/guider/profile/push`, both scopes, and the connect push) sends `set_dec_guide_mode`.

**Decision:** after the guider applies the recommendations, the daemon reads its resulting values back (`get_exposure`, `get_algo_param minMove` per axis, `get_dec_guide_mode`, `get_algo dec`, `get_backlash_comp`) and writes them into the active profile: `guide_exposure_ms`, `minimum_move`, `dec_minimum_move`, `dec_guide_mode` in the PHD2 block; `dec_algorithm` and the backlash group in the guider-advanced block. A value the guider does not report, or one the PUT boundary would refuse, keeps the profile's. The read-back is best-effort: its failure is logged and the Apply still answers 200. Clients re-read `/profile/phd2` after Apply. The Dec guide mode has no "unset" value any more: Auto is pushed like North/South/Off.

**Reasoning:** Ara owns the guider settings (§63.5) and pushes them on every connect, but Apply wrote only the guider's profile and Auto was skipped as "unset". A North the assistant applied stayed in force under Ara's Auto, and South drift went uncorrected for whole nights. Reading back instead of copying the recommendation stores what the guider actually runs (the exposure range is rounded to one of its durations; the backlash pulse is capped).

**Spec ref:** `Services/GuiderLiveService.cs` (`ApplyGuidingAssistantAsync`), `Services/GuiderService.GuidingAssistant.cs`, `Equipment/MyGuider/PHD2/PHD2Guider.GuidingAssistant.cs` (`ReadGuidingAssistantAppliedAsync`), `PHD2Guider.GuiderEngineConfig.cs` (`BuildGuiderEngineConfigMessages`); client `state/guider/guiding_assistant_state.dart`.

**Related:** #1364 item 4 (the assistant endpoints), PR #1452.

---

### 2026-10-27 — Take One refuses without a storage disk: `POST /equipment/camera/exposure` 409 (#1450)

**Endpoint(s) or area:** `POST /api/v1/equipment/camera/exposure` gains a 409; `camera.exposure_failed` can now arrive with no `camera.exposure_started` before it.

**Decision:** the exposure endpoint asks the same `StoreRefusal()` as sequence start and answers 409 Problem `title: store_unavailable` (now the `reason` `storage-unavailable` or `storage-full`: see the 2026-12-25 #1847 entry) with the user's words in `detail` ("No storage disk: nothing is mounted at …" / "The storage disk is full …"). A store lost between the 202 and the capture is refused by the §29 pre-capture check before the shutter opens; that refusal now publishes `camera.exposure_failed { frame_id, kind, reason }` with the same words, so the frame's failure reaches the client although its exposure never started. Take One ends its frame poll on a failed event for its `frame_id` and shows the reason.

**Reasoning:** found on the CM4 2026-10-27 with no drive mounted: the POST answered 202, the capture was dropped in the background with only a journal line, and the client polled `GET /frames/{id}` until exposure + 20 s and then said it "couldn't confirm the frame arrived".

**Spec ref:** `OpenAstroAra.Server/Endpoints/EquipmentEndpoints.cs` (`StartExposureAsync`), `CameraService.CaptureCoreAsync`, client `imaging_tab.dart` (`_takeOne`), `capture_progress_state.dart`.

**Related:** #1374 (the run-start refusal); tests `NoStorageDiskTest`, `CameraServiceExposureEventsTest`, client `imaging_tab_test`, `capture_progress_state_test`.

---

### 2026-10-22 — A connect announces again once the device's details are read (`details_ready`)

**Endpoint(s) or area:** WS `equipment.state_changed` (every device type).

**Decision:** a connect now emits two `equipment.state_changed` events with `state: "connected"`. The first is the state transition, published before the service has read the device; the second, `{ device_type, device_id, device_name, state: "connected", details_ready: true }`, follows once the seed read (caps, readings, switch ports) has run. The second is not a reconnect: `equipment.connected` still fires once, and the daemon's in-process transition listeners (identity reconcile, fault-log resolve) do not see it. Clients re-read the device on either event.

**Reasoning:** a client re-reading on the first event got a connected device with no details and then waited out its 15 s liveness poll (a camera removed and connected again on the CM4, 2026-10-22). Setting Connected only after the seed read was the alternative, but the seed read itself only runs on a Connected service.

**Spec ref:** `OpenAstroAra.Server/Services/EquipmentEventPublisher.cs` (`DetailsReady`); each service's `ConnectInBackground`.

**Related:** PR #1444

---

### 2026-07-27 — §38.9 live mid-run sequence editing

**Endpoint(s) or area:** `POST /api/v1/sequences/{id}/run/items`, `DELETE /api/v1/sequences/{id}/run/items?path=i,j`, `POST /api/v1/sequences/{id}/run/items/move`; WS `sequence.run_items_changed`

**Decision:** three targeted live-edit operations on an ACTIVELY RUNNING sequence — insert a container node (a target block), remove a not-yet-started node, reorder a not-yet-started node within its parent. Paths are child-index paths over the body's `Items` arrays, rooted at the body's top container. Positions at/above the parent's last started item are locked (422); removing/moving a started item is refused (409 `sequence-item-already-started` — use skip-current for the running target); edits during teardown or wind-down are refused (409 `sequence-run-not-mutable`). On success the server mutates the executor's in-memory tree, re-bases the run's progress denominator, persists the RE-SERIALIZED live tree as the stored body (file == executing plan by construction, including Newtonsoft `$id`/`$ref` numbering), and emits `sequence.run_items_changed { sequence_id, run_id, op, instructions_completed, instructions_total }`. Returns the updated `Sequence` dto. All three ops take an optional `Idempotency-Key` header with a per-run replay cache (a retry after a lost response returns the original Applied outcome instead of double-applying). The DELETE addresses its item via the query string (`?path=1,2`) — DELETE bodies are dropped by some intermediaries. The plain `PATCH /sequences/{id}` keeps its 409-while-running refusal.

**Reasoning:** the engine's `SequentialStrategy` re-snapshots container children at every instruction boundary and executes the first CREATED item, so lock-guarded pending-item mutation is picked up naturally — targeted ops ride that; a generalized PATCH-while-running was rejected because the body has no stable node ids, making "started items untouched" undiffable. Whole-body re-serialization from the live tree was chosen over JSON splicing to avoid `$id` collisions. A persist failure after tree mutation is surfaced as 500 (`sequence-live-edit-persist-failed`) rather than rolled back — the plan kept executing, so an inverse tree op is fragile; the client re-fetches and retries.

**Spec ref:** `OpenAstroAra.Server/Endpoints/SequenceEndpoints.cs` (§38.9 group), `OpenAstroAra.Server/Services/SequencerService.LiveEdit.cs`

**Related:** `RUN_REDESIGN`, the retired Run redesign doc (two moods — live mood gains scoped editing; citation key, see `design/README.md`), PORT_PLAYBOOK.md §38

### 2026-11-22 — #2168 live setting edits on a running or paused plan

**Endpoint(s) or area:** `POST /api/v1/sequences/{id}/run/fields`; WS `sequence.run_items_changed` (`op: "fields"`)

**Decision:** a fourth §38.9 live op changes SETTINGS on the active run (running or paused): body `{ "changes": [ { "path": [i,j], "target": "item"|"condition"|"trigger", "index": n|null, "key": "ExposureTime", "value": 180 } ] }`, applied all-or-nothing through the same envelope (edit lock, state re-checks, re-serialized body persisted, WS event, checkpoint, `Idempotency-Key` replay). An empty path addresses the body's top container. `key` must be a public writable `[JsonProperty]` of a plain value type (number, string, bool, enum, date/time, `BinningMode`) or a Switch Filter's `FilterInfo` (matched to the profile's filter of that name, else its position, as on load; a filter the wheel lacks is refused). Target coordinates, time sources and lists stay read-only mid-run; run counters (`ExposureCount`, `CompletedIterations`) and structure keys are refused (422), as is a value that adds a new issue to the item's own `Validate()` (every old value is put back). Any item status is allowed, NINA-style: items read their fields when they start, so the frame in hand keeps its settings and every later step uses the new ones; finished counts stay. The client sends only the keys it changed (`scalarFieldChanges`), never a whole body, plus `base_modified_utc` (the stored record's `modified_utc` its paths were worked out against): when the plan changed since, nothing is applied and the answer is 409 `sequence-plan-changed`, so the client reloads, moves its edits onto the new copy and sends again. Adding or removing conditions/triggers mid-run stays refused client-side; `PATCH` keeps its 409-while-running refusal.

**Reasoning:** the rig on 2026-11-21 changed 5 s → 180 s while paused and the run kept 5 s with no clear message. NINA edits the live sequence; Ara's executor already holds a live tree, so setting the live object is the whole engine change. A key-level op (not a body PATCH) keeps the daemon's run counters authoritative.

**Spec ref:** `OpenAstroAra.Server/Services/SequencerService.LiveEdit.cs` (`SetRunFieldsAsync`), `client/openastroara_client/lib/state/sequencer/sequence_editor_state.dart` (`applyLiveEdits`)

**Related:** #2168, §38.9 above

### 2026-07-27 — §38.10 resume refinement (re-center + optional refocus)

**Endpoint(s) or area:** `POST /api/v1/sequences/{id}/resume` (optional body added); WS `sequence.resume_recentering`

**Decision:** the resume route accepts an optional `{ "recenter": bool, "refocus": bool }` body. When the run is still paused on the SAME target it paused on (reference identity of the RUNNING target (a DSO container, or a Simple Mode block with its slew or AboveHorizonCondition; for Simple Mode blocks, with none running, the first block that has not run, while the deep-sky path keeps its first-container fallback), snapshotted in OnPauseEntered), the daemon plate-solves + re-centers — and on request runs an autofocus sweep — BEFORE releasing the pause gate, while the engine is suspended and the rig idle. Absent body = `recenter=true, refocus=false`, so pre-§38.10 clients gain the pointing refinement transparently. The choice/prompt lives CLIENT-side pre-resume (dialog on the Resume tap): a daemon-side prompt would hold the gate hostage to a client that may be gone. Refinement is bounded (5-min re-center cap), best-effort (no solver/equipment → skip + honest notification, mirroring §35's verify-pointing messages), single-flight per run (a double-tapped Resume neither re-runs it nor yanks the gate open mid-solve), cancelled by Abort/Stop, and ALWAYS ends in a gate release. The §35 safety auto-resume and the star-lost recovery re-center through `GetActiveTargetCoordinatesAsync`, which finds a Simple Mode block the same way.

**Reasoning:** reuses the §35 `TryRecenterQuietlyAsync` machinery (ICenteringService.CenterOnTarget + bounded token) and the sequencer's own `IAutofocusExecutor` (same sweep the RunAutofocus instruction uses) rather than injecting instructions into the plan — no live-edit locking concerns and works regardless of the paused position. Rejected: the §48 WS-prompt pattern (fire-and-forget fits auto-flats; a blocking resume prompt does not).

**Spec ref:** `OpenAstroAra.Server/Services/SequencerService.ResumeRefinement.cs`, `SequenceEndpoints.cs` resume route

**Related:** §35 (SafetyReactionService recenter), §59 (autofocus executor), `RUN_REDESIGN` (retired; citation key, see `design/README.md`)

### 2026-08-05 — §12c.2 frame statistics + §44 mirror naming + §29 storage identifiers

**Endpoint(s) or area:** `GET /api/v1/frames/{id}/histogram` (new); `GET /api/v1/server/backup-stream/queue` entry shape (`relative_path` added); `POST /api/v1/storage/configure` (`uuid` field accepts a `/dev/` node path; empty `confirm_label` legal only for truly label-less drives)

**Decision:**
- `frames/{id}/histogram` returns the frame's RAW 16-bit statistics: 128 bins (ADU >> 9) for plotting, exact mean/SD/median/MAD from a full-resolution count pass, min/max with their pixel counts, true-rail clip fractions (exactly 0 / 65535 — the 512-ADU-wide bottom bin would flag every bias-level dark as clipped), and the catalog's width/height/bit-depth/stars/hfr/gain/offset merged fresh at serve time (analysis lands asynchronously). Pixel stats cache as `<stem>.hist.v2.json` beside the §65.4 preview variants, warmed for free during the capture-time preview pre-warm.
- Backup-stream queue entries carry `relative_path`: the frame's §29-templated path relative to the store root, forward-slashed; null for frames outside the current store (drive swapped) or from older servers. The desktop mirror reproduces the layout under `Backups/<host>/`, sanitizing every segment independently — a compromised server cannot escape the mirror root; absolute rig paths never cross the wire.
- Storage configure accepts a `/dev/[A-Za-z0-9]{1,32}` node path as the identifier for the blank-disk case (no filesystem → no UUID); fstab always pins the post-mkfs filesystem UUID, never a device path. Empty confirm-label passes the server only when the drive's ACTUAL label is equally empty (helper re-checks); the client adds a type-ERASE bar for that case, deliberately client-side-only.

**Reasoning:** statistics computed rig-side because the client only ever holds the stretched JPEG — the numbers must come from the raw pixels, and the Pi already has them in memory at preview time. `relative_path` rather than client-side re-derivation because only the server knows which template expanded and against which store root.

**Spec ref:** `OpenAstroAra.Server/Endpoints/ImageEndpoints.cs` (histogram), `Services/BackupStreamService.cs`, `Services/StorageDeviceService.cs`. NOTE: `openapi.yaml` was broadly stale when this was written (frozen pre-§29/§44/§45/§63/§64); superseded by the #1131 regenerated snapshot, which describes these.

**Related:** PR #923 (§29 arc), branch backup-mirror-names (§44 naming, §12c.2 statistics), CHANGELOG [Unreleased]

### 2026-08-06 — §29 exFAT store + user-triggered disk check

**Endpoint(s) or area:** `POST /api/v1/storage/configure` (`filesystem` field: `exfat` default | `ext4`); `POST /api/v1/storage/check` (new)

**Decision:** the store drive formats as exFAT by default — the remote-imaging workflow is "pack up, pull the drive, read it on any PC at home", and exFAT is the only filesystem Windows and macOS both read/write natively with no drivers. ext4 remains the rig-resident option. exFAT has no journal, so recovery after an unclean power cut is the new `/storage/check`: unmount → `fsck.exfat -y` (or `e2fsck -f -y` for ext4) → remount, result code `clean` or `repaired`. Deliberately user-triggered (a Storage-panel button), never automatic on mount — Joey's explicit call. Same 409 exclusions as configure (active run, in-flight exposure, capture scan) and the same scan-lock exclusivity. Helper mounts exFAT with `uid/gid` options (exFAT carries no Unix ownership; chown is skipped), and fstab still pins the filesystem UUID.

**Reasoning:** journaling's real benefit is bounded blast radius + automatic repair; with temp+rename frame writes, an on-rig fsck one tap away, the §28.8 rescan, and the mirror as second copy, that benefit no longer outweighed native take-home readability. NTFS (journaled + Windows-native) lost on macOS being read-only and the younger ntfs3 driver; FAT32 is disqualified by the 4 GB file cap (§77 SER); LKL/desktop ext4 drivers rejected (kernel-fork dependency, GPL, privileged raw-device access, corruption risk in the very scenario ext4 was chosen against).

**Spec ref:** `packaging/debian/opt/openastroara/scripts/configure-storage.sh` (`--fs`, `--check`), `Services/StorageDeviceService.cs`, `Endpoints/SystemEndpoints.cs`. openapi.yaml was still pending its refresh when this was written; superseded by the #1131 regenerated snapshot.

**Related:** PR #923 (§29 arc), CHANGELOG [Unreleased]

### 2026-08-07 — §65 stretch echo + §65.4 cache maintenance + §36 add-on catalogs & seeds

**Endpoint(s) or area:** `POST /api/v1/frames/{id}/preview` (response headers `X-Ara-Stretch-Black/Midtone/White`; knobless manual auto-seeds); `GET/DELETE /api/v1/storage/cache` (new); `GET /api/v1/data-manager/packages` (six new catalog ids; seven with `wr-stars`, below); `GET /api/v1/data-manager/dso-catalog` (magnitude-less nebulae pass the cull); `GET /api/v1/catalogs` (six new toggleable sets; seven with `wolf-rayet`)

**Decision:**
- A manual-palette preview request with all three knobs null no longer applies the profile's static seeds (absolute-range values that render linear astro data black — signal lives below 2% of full scale). The server derives bp/mp/wp from the image's own STF statistics and echoes whatever manual values it ACTUALLY rendered with via `X-Ara-Stretch-*` response headers, so client sliders can always match the pixels. Headers only on manual renders; calibration frames still force linear and carry none.
- `GET /storage/cache` measures and `DELETE /storage/cache` sweeps the §65.4 sidecars (`*.thumb.jpg`, `*.preview.*.jpg`) under the save directory — best-effort, inaccessible-dir-safe, never touches FITS. Deletion is always recoverable: sidecars re-render on demand and via the boot warmer, hence a 200 with `{files, bytes}` rather than any confirmation ceremony server-side (the client owns the confirm dialog).
- Six add-on catalog packages (`sharpless-hii`, `ldn-dark`, `barnard-dark`, `vdb-reflection`, `abell-pn`, `arp-peculiar`) join the curated set — commit-pinned in `open-astro/sky-data` @ 9ce09f7, SHA-256-verified, normalized to the exact OpenNGC column layout so `SkyCatalogReader` needs no new parser. `SkyCatalogService` merges every installed DSO source (cache invalidates on install — no restart) and `/catalogs` grows six sets.
- A seventh, `wr-stars` (717 Galactic Wolf-Rayet stars, Sheffield catalogue / Rosslowe & Crowther 2015, sky-data @ 05404eb), uses type `WR*`: `/dso-catalog` passes those rows regardless of magnitude so the client's offline search resolves any WR number, and the client ranker skips star types. `/catalogs/wolf-rayet` overlays them.
- The `.deb` bundles every curated package as a seed under `/opt/openastroara/seed-data/{id}/` (`packaging/seed-manifest.tsv` drives `build-deb.sh`; `DataManagerSeedManifestTest` locks it to the curated list). Boot installs missing packages from seeds; a Download request prefers a verifying seed over the network — offline-first for remote sites.
- `/dso-catalog`'s mag ≤ 12 cull no longer drops magnitude-less rows of nebula types (HII/EmN/RfN/DrkN/Neb/Cl+N/SNR/PN) — an integrated magnitude is a number those objects don't have, and requiring it made every Sh2/LDN/Barnard row unreachable by planning. Magnitude-less rows of other types (stars except `WR*`, which pass regardless of magnitude — see the `wr-stars` bullet; dup stubs) stay dropped.

**Reasoning:** header echo (not a JSON envelope) keeps the preview response a plain image body — existing consumers unaffected, and the knobs are metadata about the render, which is what headers are for. Seeds reuse the exact pinned artifacts + SHA path rather than a parallel format so one verification chain covers network and bundle installs.

**Spec ref:** `Endpoints/ImageEndpoints.cs`, `Endpoints/SystemEndpoints.cs`, `Services/{DataManagerService,SkyCatalogService,SkyCatalogReader,PreviewCacheMaintenance,ThumbnailWarmerService}.cs`, `packaging/{build-deb.sh,seed-manifest.tsv}`. openapi.yaml was still pending its refresh when this was written; superseded by the #1131 regenerated snapshot.

**Related:** branch library-photos-redesign, CHANGELOG [Unreleased]

### 2026-09-20 — #1068 run ETA published by the sequencer

**Endpoint(s) or area:** `GET /api/v1/sequences/{id}/state` (`SequenceRunStateDto`), WS `sequence.progress` (and the other run-lifecycle frames `EmitAsync` publishes), `sequence.instruction_failed` and `sequence.run_items_changed` payloads.

**Decision:** *(Superseded in part by the #1080 entry below: the client shows the daemon figure first and the observed rate only as a fallback; a `TakeExposure`/`WaitForTime`/`WaitForTimeSpan` that estimates zero costs zero rather than the 15 s nominal; a DISABLED subtree is out of the total; a `ParallelContainer` pass costs its longest child.)* two optional fields, `estimated_total_seconds` and `estimated_remaining_seconds` (double, null until the run tree has loaded), computed by `RunEtaEstimator` from the LIVE tree: a leaf costs its own `GetEstimatedDuration()` (TakeExposure = exposure time, WaitForTime = the wait, …) or a flat 15 s when it reports none; a container multiplies its children by its `LoopCondition.Iterations`; remaining credits terminal leaves (finished/failed/skipped/disabled), completed loop passes, and counts only the unfinished children of the pass in progress. The client's `estimateRunEta` body walk is deleted; its header keeps only the display blend (observed elapsed rate once ≥10 % and ≥2 leaves are done, else the daemon's remaining figure, else nothing is shown).

**Reasoning:** the client re-implemented a cruder copy of the sequencer's duration model (exposure × iterations + 15 s/instruction) because run state never exposed it — a duplicate of execution-side logic that drifted as instructions gained real estimates. The daemon owns the tree and its statuses, so it is the only place a remaining figure that credits completed passes can be computed.

**Spec ref:** `Services/RunEtaEstimator.cs`, `Services/SequencerService.cs` (`RunState.EstimatedSeconds`, `EmitAsync`), `Services/SequencerService.LiveEdit.cs`, `Contracts/SequenceDtos.cs`. openapi.yaml was still pending its refresh when this was written; superseded by the #1131 regenerated snapshot.

**Related:** #1068 (from the 2026-09-20 client/server separation audit), CHANGELOG [Unreleased]

### 2026-10-20 — §63.4 deleting a profile asks about its guider twin

**Endpoint(s) or area:** `DELETE /api/v1/profiles/{id}` gains `?guider_profile=keep|delete` (default `keep`) and `?dark_library=keep|delete` (default `delete`, meaningful only with `guider_profile=delete`) and answers **200** `ProfileDeleteResultDto { guider_profile: "deleted" | "queued" | "kept" | "not_found" | "failed", reason? }` instead of 204; an unknown value is 400. New `GET /api/v1/profiles/{id}/guider-twin` → `GuiderTwinPreviewDto { twin_names[], exists (bool|null), shared, shared_with?, selected_on_daemon, can_delete_now, reason? }`.

**Decision:** the guider twin is deleted only on an explicit `guider_profile=delete`, so an older client (no parameter) never deletes guider data without the user being asked; the old fire-and-forget delete is gone. The delete is awaited (bounded at 15 s, not by the request's abort) and its outcome returned, so the dialog can say what happened. The daemon refuses `delete_profile` while any of its equipment is connected, so the service releases the equipment, deletes, re-ensures the active profile's twin when the selected one went, and reconnects — only from a Stopped guider; a guiding / calibrating / looping guider, no guider, or a timed-out daemon queues the delete in `{profileDir}/guider-twin-deletes.json`, drained on the next guider connect (after `get_profiles`, before the twin ensure, with no reconnect of its own) and on the first idle ping tick. A queued name a live ARA profile maps to again is dropped, unless the entry was queued as shared (the user ticked the box for a twin another profile shares), which deletes regardless, as the immediate path would. Under an imaging run or a polar alignment a delete never releases the guider's equipment: the preview answers `can_delete_now: false` with the reason and the delete is queued (the connect-path drain is exempt: a connect releases and reconnects the equipment itself, so a queued delete runs inside that window). `exists: null` means no guider is connected; `shared` is computed from the ARA profile list (trimmed, case-insensitive name match, the same rule the rename hook uses).

**Reasoning:** the silent delete failed nearly every time (the guider's equipment is connected whenever the guider is) and told nobody; a user deleting a rig they spent a night calibrating deserves the question, and an answer.

**Spec ref:** `Endpoints/ProfilesEndpoints.cs`, `Contracts/GuiderTwinDtos.cs`, `Services/GuiderService.ProfileLifecycle.cs` (`DescribeAraGuiderTwinAsync`, `DeleteAraGuiderProfileAsync`, `DrainPendingTwinDeletesAsync`), `Services/GuiderTwinDeleteStore.cs`, `PHD2Guider.GuiderProfile.cs` (`DescribeGuiderProfilesAsync`, `DeleteGuiderProfilesAsync`, `BeforeAraProfileEnsureAsync`); client `widgets/profile/delete_profile_dialog.dart`, `models/guider_twin.dart`, `services/profile_api.dart`.

**Related:** PORT_PLAYBOOK §63.4 lifecycle table; tests `ProfilesEndpointsGuiderHooksTest` (§63.4 group), `GuiderFakeIntegrationTest` (§63.4 group), client `delete_profile_dialog_test.dart`, `launch_profile_screen_test.dart`.

---

### 2026-10-13 — #1155 run ETA: the duration-model contract, the running-leaf credit, disabled leaves out of the count

**Endpoint(s) or area:** `GET /api/v1/sequences/{id}/state` and WS `sequence.progress` (`estimated_total_seconds` / `estimated_remaining_seconds`, `instructions_total` / `instructions_completed`; no wire change); the client's run-header blend.

**Decision:** (1) *Supersedes #1080 item (3).* An instruction declares that its `GetEstimatedDuration()` is a real figure by implementing `IEstimatesOwnDuration` (OpenAstroAra.Sequencer); for such an instruction zero means zero seconds and costs nothing. Every instruction that overrides the estimate carries the contract (`TakeExposure`, `WaitForTime`, `WaitForTimeSpan`, `TrackingProbe`, `SetReadoutMode`, `SetUSBLimit`, `Dither`, `SkyFlats`, `CoolCamera`, `WarmCamera`, `FlatPanelFlats` — a reflection test enforces it), so a readout-mode or USB-limit change now costs 0 rather than the 15 s nominal. An instruction without the contract returns the base `Zero` placeholder, which still means "no estimate" and costs the nominal. (2) A RUNNING leaf is charged only its unspent part in the REMAINING figure: `SequenceItem` stamps `RunningSinceUtc` (`IRunningSince`) on its first entry into RUNNING and the estimator subtracts the elapsed time, never below zero; the TOTAL keeps the full cost (it is the plan, not the clock). An instruction whose estimate is already "time left from now" opts out through `IEstimatesOwnDuration.EstimateIsRemaining` (true on `WaitForTime`), so it is not credited twice. Leaves with no estimate are credited too (a slew reads 0 after its 15 s). (3) `instructions_total` and `instructions_completed` leave DISABLED items and subtrees out, so the counts and the time estimate cover the same items. (4) A live-edit MOVE bumps the run tree version (`RunState.NoteTreeChanged`) even though no count changed, so the cached walk is refreshed. (5) The client consults the daemon's remaining figure before its `completed >= total` guard: at a loop-pass boundary every leaf is done while passes remain.

**Reasoning:** the hand-kept type list silently dropped every later instruction with a duration model; a full-cost charge for a running 300 s exposure overstated the remaining time by up to five minutes; a disabled block counted in the denominator but not in the time; a move never reached the cache; the client blanked the header at each pass boundary.

**Spec ref:** `OpenAstroAra.Sequencer/Interfaces/IDurationModel.cs`, `OpenAstroAra.Sequencer/SequenceItem/SequenceItem.cs`, `Services/RunEtaEstimator.cs`, `Services/SequencerService.cs` (`CollectLeaves`, `RunState.NoteTreeChanged`), `Services/SequencerService.LiveEdit.cs`, `client/…/lib/models/sequence/run_eta.dart`; tests in `RunEtaEstimatorTest`, `SequencerLiveEditTest`, `run_eta_test.dart`.

**Related:** #1155 (from the #1088 review notes), CHANGELOG [Unreleased]

### 2026-09-21 — #1080 run ETA follow-ups: blend order, item sets, side effects, per-tick cost

**Endpoint(s) or area:** `GET /api/v1/sequences/{id}/state` and WS `sequence.progress` (`estimated_total_seconds` / `estimated_remaining_seconds`, no wire change); the client's run-header blend.

**Decision:** (1) the client shows the daemon's remaining figure whenever it is present (a non-negative number); the observed elapsed rate is only the fallback for a daemon that sent none. This reverses the #1068 blend order. (2) `estimated_total_seconds` and `estimated_remaining_seconds` count the same items: a DISABLED subtree is out of both (a SKIPPED one is credited for the pass in progress only, since `ResetProgress()` re-runs it on the next loop pass); a `ParallelContainer` pass costs its longest child, not the sum. (3) *(Superseded by the #1155 entry above: the set is now whatever implements `IEstimatesOwnDuration`.)* An instruction with a duration model of its own (`TakeExposure`, `WaitForTime`, `WaitForTimeSpan`) that estimates zero costs zero (an unset or invalid exposure of 0, an already-passed wait); only an instruction whose base estimate is the `Zero` placeholder gets the 15 s nominal. (4) `WaitForTime.GetEstimatedDuration()` no longer assigns `RolloverTime`: an estimate never writes the live tree. (5) The two tree walks are cached against a run tree version (bumped when a leaf changes status or the run reaches a lifecycle state through the `State` setter; pause/resume go through `TryTransition` and rely on the TTL; never bumped on a same-status progress tick) plus a 250 ms TTL on a monotonic clock for the time-based estimates, so the per-report checkpoint, every WS publish and every `GET …/state` share one walk per tick and a lifecycle frame is never stale. Known limits, unchanged: a loop gated only by a `TimeCondition`/`TimeSpanCondition`/horizon (no `LoopCondition`) counts as one pass; `estimated_total_seconds` is not constant across a run when the body holds a `WaitForTime` (it estimates time-until-target), so a consumer must not treat the total as fixed.

**Reasoning:** the observed rate counts leaves, not loop passes (a SmartExposure of 60×120 s is two leaves) and its elapsed time includes pauses, so it was worst on exactly the loop-heavy sequences the daemon figure was built for; a total that counted disabled blocks the remaining figure credited read as progress that never happened; the estimator ran per capture tick on ARM64.

**Spec ref:** `Services/RunEtaEstimator.cs`, `Services/SequencerService.cs` (`RunState.EstimatedSecondsLocked`), `OpenAstroAra.Sequencer/SequenceItem/Utility/WaitForTime.cs`, `client/…/lib/models/sequence/run_eta.dart`; tests in `RunEtaEstimatorTest` and `run_eta_test.dart`.

**Related:** #1080 (from the #1077 reviews), CHANGELOG [Unreleased]

### 2026-09-20 — #1067 Alpaca device-name lookup proxied through the daemon

**Endpoint(s) or area:** `GET /api/v1/equipment/guider/alpacadevicenames?host=<host>&port=<1..65535>` (new).

**Decision:** the daemon performs `GET http://host:port/management/v1/configureddevices` (3 s cap, plain http) and answers `200 {"names": {"<devicetype>/<devicenumber>": "<DeviceName>"}}` with the type lowercased (`"camera/1"`). Entries missing a type, number or name (or with an empty name) are skipped. An unreachable host, non-2xx answer or malformed body yields `200 {"names": {}}` (best-effort labelling, never an error status). Empty host or an out-of-range port is a 400. The client's direct call to the Alpaca host is deleted.

**Reasoning:** this was the one place the Flutter client reached equipment without the daemon, and it failed whenever the client machine could not route to the rig's Alpaca LAN. Only the JSON body is parsed and only names come out, on a trusted-LAN surface (§52/§67).

**Spec ref:** `Services/AlpacaManagementClient.cs`, `Endpoints/EquipmentEndpoints.cs` (`GetAlpacaDeviceNamesAsync`), `Contracts/EquipmentDtos.cs` (`AlpacaDeviceNamesResponseDto`). openapi.yaml was still pending its refresh when this was written; superseded by the #1131 regenerated snapshot.

**Related:** #1067 (from the 2026-09-20 client/server separation audit), CHANGELOG [Unreleased]
### 2026-09-20 — #1066 filter-wheel first-connect home moves daemon-side

**Endpoint(s) or area:** `POST /api/v1/equipment/filterwheel/connect` (side effect); no wire change.

**Decision:** the FIRST successful connect of a given wheel (by Alpaca UniqueId) per daemon session claims the home at connect time; the decision is taken on the first refresh tick (the seed read, or a later 2 s tick of the same connection) that reads a KNOWN position — if it is not slot 0 the daemon commands `Position = 0` in the background (the same path as `POST /filterwheel/change`). Already-at-0 counts as homed. A later (re)connect of the same wheel — including the §42.3 auto-reconnect — never re-homes, whether or not the first connection ever reported a position. An explicit filter change accepted while the decision is pending (`POST /filterwheel/change` or a sequence `SwitchFilter`) retires it: a requested slot is a deliberate position and is never overridden by the home. The pending window is bounded to the seed read plus four ticks (~8 s); a wheel still reporting an unknown position after that is left alone (logged). The client's own first-launch home (`ExposureController._homeToSlot0`) and its `homing` UI flag are deleted; the picker follows the wheel's observed `current_slot` like any other move.

**Reasoning:** unrequested hardware motion was client policy, so it only happened when a client was attached and once per app session — the daemon is the hardware orchestrator (PORT_DECISIONS 2026-07-15) and the once-per-session guard there also protects a running sequence from a reconnect-triggered re-home.

**Spec ref:** `Services/FilterWheelService.cs` (`ConnectInBackground`, `ClaimFirstConnectHome`, `NeedsHomeToDefaultSlot`).

**Related:** #1066 (from the 2026-09-20 client/server separation audit), CHANGELOG [Unreleased]
### 2026-09-20 — #1065 cooling-fan interlock moves daemon-side

**Endpoint(s) or area:** `POST /api/v1/equipment/camera/cooler` (now also syncs the fan; a failed sync is an `equipment.fault`, the call's own status is unchanged); `POST /api/v1/equipment/switch/{id}/value` (new 409 refusal).

**Decision:**
- *(Superseded in part by the #1076 entry below: ordering on cooler-on, the cached-value skip, the never-fails rule and the fault sentences.)* After a committed cooler write the daemon writes the first connected switch whose name contains "Thermal Switch" and which exposes a writable port named "Fan" to that port's own `max` (cooler on) or `min` (cooler off). No such switch = no-op; a port whose CACHED value already holds the target is not re-written (the §58 warm ramp calls the cooler once a minute), so a stale cache under a failing port read can skip a write (#1076). A failed fan write never fails the cooler call (the cooler change has landed, and the §58 warm ramp must reach its final cooler-off): it is published as an `equipment.fault` of kind `op_error` for the switch ("the cooler is on|off, but the cooling fan could not be synced (…) — check the fan") and logged.
- A switch-value write that takes that same Fan port to `value <= min` is refused with 409 unless the camera resolved with `runtime.cooler_on == false` (a not-connected camera also reads as off). While a connected Thermal Switch's port snapshot has not been read yet (up to one refresh interval after connect) the port cannot be identified, so a write of `value <= 0` to ANY of its ports is held to the same rule — it asks the camera exactly like an identified fan-off, so it goes through when the cooler resolves off (a fan-on or a mid-range value is never held). A switch that is not Connected (Error / Disconnected / unknown id) gets the write path's own "not connected" refusal, never the fan one. Cooler on, or no camera service / a throwing status read, refuses. ~~Known gap (#1076): a connected camera whose `CoolerOn` property read fails is reported as `cooler_on: false` by `CameraStateDto`, so that case is allowed.~~ Closed by the #1076 entry below (`cooler_state_known`). Superseded there as well: the cooler-on fan write now happens BEFORE the cooler write (not after), a cooler-on always writes the fan (no cached-value skip), a failed fan write refuses a cooler that is currently off, and the fault sentences are now "the cooling fan could not be started (…) — check the fan" / "the cooler is off, but the cooling fan could not be stopped (…) — check the fan". The refusal `detail` is the user-facing sentence the client used to generate locally.
- The client's own fan sync and fan-off pre-check are deleted; it renders the server's `detail` verbatim.

**Reasoning:** the client-side interlock only covered the client's own buttons — the §58 unattended shutdown's warm ramp, a second client or a direct API call all bypassed it. The daemon services are where those paths meet. ~~Not yet covered (#1076): the sequencer's `SetSwitchValue` instruction writes the switch raw~~ (covered by the #1076 entry below) and ~~its `CoolCamera`/`WarmCamera` mediator stubs never reach `SetCoolerAsync`~~ (closed by #1187: every set-point and cooler write in `CoolCamera`/`WarmCamera` goes through `SetCoolerAsync`). The camera's `GetAsync` is the probe (cached runtime state), resolved lazily (`Func<>`) to break the CameraService ↔ SwitchService construction cycle; the camera's own post-cooler fan write bypasses the interlock (`ICoolingFanActuator`) because the cached cooler state may still read on for one tick.

**Spec ref:** `Services/CoolingFanInterlock.cs`, `Services/CameraService.cs` (`SyncCoolingFanAsync`), `Services/SwitchService.cs` (`FanOffRefusalForAsync`), `Endpoints/EquipmentEndpoints.cs`.

**Related:** #1065 (from the 2026-09-20 client/server separation audit), CHANGELOG [Unreleased]

### 2026-09-21 — #1072/#1078 MoveAxis band snapping, secondary fallback, time-based settle

**Endpoint(s) or area:** `POST /api/v1/equipment/telescope/moveaxis` (behaviour of the rate guard; no wire change).

**Decision:** the daemon caches each pad axis's AxisRates as `[Min, Max]` bands (read with the capabilities, never on the nudge path). A nonzero rate is SNAPPED (sign preserved): inside a band → unchanged; above the top band → that max; ~~below the lowest band → that min~~ (since #1085, raised only while within 4× of it, refused with 409 when slower — see the #1085 entry below); in a gap between bands (a discrete-rate mount has `Min == Max` steps) → the nearest band edge. An axis with no known bands still refuses (409). A secondary axis whose AxisRates never answered (unknown) while the primary's are known borrows the primary's bands (logged once per session) instead of losing N/S for the session; an honestly empty secondary (the mount offers no rates) stays refused, since MoveAxis on it throws by spec. The cache settles when both reads completed, when `CanMoveAxis` is false, or 30 s of wall clock after connect with a read still throwing — a burst of command-triggered refreshes can no longer exhaust the retries in a second. The capabilities' `move_axis_rates_deg_per_sec` list is ~~unchanged (both endpoints of every band, capped at the secondary's max)~~ (since #1126, the endpoints of the bands clipped to the secondary's floor AND ceiling — see the #1126 entry below; since #1230, the endpoints of the primary∩secondary band intersections — see the #1230 entry).

**Reasoning:** #1064 capped only the maximum, so a picker preset under a band's minimum or in a gap between discrete steps was forwarded verbatim and rejected by the driver as a 500-shaped InvalidValue; #1069's review flagged the pass-counted settle and the secondary-axis regression. Snapping keeps every forwarded rate one the mount advertised.

**Spec ref:** `Services/TelescopeService.cs` (`SnapMoveAxisRate`, `ShouldSettleAxisRates`, `ReadAxisBands`, `EndpointsOf`), `OpenAstroAra.Test/TelescopeMoveAxisClampTest.cs`.

**Related:** #1072, #1078 (from the #1069 reviews), CHANGELOG [Unreleased]

### 2026-09-21 — #1079 in-flight home token; SwitchFilter before the slot list

**Endpoint(s) or area:** `POST /api/v1/equipment/filterwheel/change` and the sequencer's `SwitchFilter` (mediator `ChangeFilter`); no wire change.

**Decision:** the first-connect home carries a generation token when dispatched; every explicit change (REST or `SwitchFilter`), disconnect, connection loss, newer connect and dispose bump it, and the home task re-checks it under the gate right before its `Position = 0` write and steps aside (logged) if it moved — so a change accepted after the decision but before that re-check is never followed by the home (the token check and the device write are not one atomic step — no device I/O runs under the gate — so a change that lands in the microseconds between them is the one residual window). A `SwitchFilter` retires the pending/in-flight home first, before anything else it does and whether or not the change itself goes ahead; one that arrives before the wheel's slot list has been read then waits up to 6 s for it (polling the cache, no device I/O of its own) instead of being skipped. Dispose logs a still-pending home like disconnect does.

**Reasoning:** #1073's review scoped the guarantee to "accepted while the decision is pending"; the sub-millisecond dispatch window and the boot-auto-connect-then-first-SwitchFilter case both let the daemon park on 0 behind a sequence that believed it had switched.

**Spec ref:** `Services/FilterWheelService.cs` (`HomeInBackground`, `HomeStillWanted`, `RetirePendingHome`), `Services/FilterWheelService.Sequencer.cs` (`WaitForSlotsAsync`), `OpenAstroAra.Test/FilterWheelFirstConnectHomeTest.cs`.

**Related:** #1079 (from the #1073 reviews), CHANGELOG [Unreleased]

### 2026-09-21 — #1085 bounded snap-up on MoveAxis; presets respect the reported minimum

**Endpoint(s) or area:** `POST /api/v1/equipment/telescope/moveaxis` (behaviour of the rate guard; no wire change); the client's speed-preset ladder.

**Decision:** a requested magnitude below the axis's lowest band minimum is raised to that minimum only while it is within `SnapUpBoundFactor` (4×) of it; anything slower is refused with 409 ("… more than 4x slower than the mount's slowest rate … Pick a faster speed") rather than turned into a nudge many times faster than picked. Client (since #1126, legacy path only — the picker is built from `move_axis_rate_bands_deg_per_sec`, see the #1126 entry; the endpoint-list reading below applies only to a daemon that predates the bands): the daemon publishes both ends of every band in `move_axis_rates_deg_per_sec`, so two reported rates are read as one band `[min, max]`: the percentage presets of `max` drop every value under `min`, and when any was dropped the minimum itself is offered as the slowest chip ("min · 2°/s"; a preset landing exactly on `min` keeps its percentage label). A single rate keeps the plain preset ladder; a driver ladder of three or more rates is still shown verbatim (previously two rates were shown verbatim as two chips).

**Reasoning:** #1082's reviews: on a mount whose lowest band starts high, the 1 % preset snapped up to the band minimum moved the mount 17–33× faster than the user picked with only a server-side log.

**Spec ref:** `Services/TelescopeService.cs` (`SnapMoveAxisRate`, `SnapUpBoundFactor`), `client/…/lib/util/slew_rates.dart`, tests in `TelescopeMoveAxisClampTest` and `slew_rates_test.dart`.

**Related:** #1085, CHANGELOG [Unreleased]

### 2026-09-21 — #1075 filter-wheel policy section (home on first connect)

**Endpoint(s) or area:** `GET/PUT /api/v1/profile/filter-wheel/policy` (new); `profile.json` gains `filter_wheel_policy` (optional, back-filled to the default by the normalizer).

**Decision:** `{ "home_on_first_connect": bool }` (default `true`). `FilterWheelService.ConnectInBackground` reads the policy off the gate at connect; when off, the once-per-session claim is still consumed but no home is decided (logged), so turning the policy on later never homes an already-connected or reconnecting wheel mid-session. A failing policy read falls back to the default (home on), logged. Whole-section PUT like every other profile section; no validation beyond the JSON shape.

**Reasoning:** #1073's reviews: the daemon-side home moved hardware on a manual connect too with no user-facing switch; a mono rig that lives on Hα had no way to opt out.

**Spec ref:** `Contracts/ProfileDtos.cs` (`FilterWheelPolicyDto`), `Contracts/ProfileSnapshotDto.cs`, `Services/ProfileSnapshotNormalizer.cs`, `Services/{File,InMemory}ProfileStore.cs`, `Endpoints/ProfileEndpoints.cs`, `Services/FilterWheelService.cs` (`HomeOnFirstConnectEnabled`), client `state/settings/filter_wheel_policy_state.dart`, settings/help registry `eq.filterwheel.home_on_first_connect`.

**Related:** #1075 (from the #1073 reviews), CHANGELOG [Unreleased]

### 2026-09-21 — #1076 cooling-fan interlock: sequencer path, fail-closed states, fan-first, late connect

**Endpoint(s) or area:** `POST /api/v1/equipment/camera/cooler`, `POST /api/v1/equipment/switch/{id}/value`, the sequencer's `SetSwitchValue`, `CameraStateDto` (new optional `cooler_state_known`, default true).

**Decision:**
- The sequencer's `SetSwitchValue` goes through the same fan-off interlock as the REST write; a refusal fails the instruction (`EquipmentRefusedException` with the refusal sentence) so Attempts / `instruction_failed` engage.
- `CameraStateDto.cooler_state_known` is false when the `CoolerOn` property read threw this pass (`cooler_on` then reads false by fallback). The interlock treats that, or a camera in `Error`, as UNKNOWN (fan-off refused); a camera that is not connected (`Disconnected`, or no camera device configured at all) reads as cooler off — no TEC this daemon started can be running — and so does a camera whose capabilities report `has_cooler: false` (its `CoolerOn` read throws on every pass, which is definitively "no TEC", not unknown).
- Cooler ON: the fan is written FIRST (always — a stale cached port value never skips it). If the rig has a fan port and that write fails while the cooler is not KNOWN to be on (currently off, or its `CoolerOn` read threw this pass — unknown fails closed), the call is refused with 409 ("the cooling fan could not be started … check the fan") and an `op_error` fault is published; nothing was committed. With the cooler KNOWN to be on (a set-point change; the §58 unattended warm ramp's once-a-minute steps) a failed fan write is the same fault + log but never fails the call. The warm ramp is itself robust to a refused or rejected step (`UnattendedShutdownService.WarmCoolerAsync` logs it, stops stepping, and still issues its final cooler-off and the disconnect), so an unreadable cooler state mid-ramp can never leave the TEC on. Cooler OFF: cooler write first, then the fan (skipped when the cached port already holds the floor); a fan-off failure never fails the call (fault + log, as before).
- A Thermal Switch that connects while the camera is (known to be) cooling has its fan started as part of the connect (best-effort, fault on failure).

**Reasoning:** the #1070 reviews listed these as the interlock's remaining holes: the raw sequencer write, the fail-open `CoolerOn`-read-fails / camera-dropped states, the "TEC on, fan off" window on cooler-on, the cache short-circuit skipping a needed fan-on, and a switch connecting after the cooler.

**Spec ref:** `Services/CoolingFanInterlock.cs` (`CoolerStateFor`, `FanSyncRequest`), `Services/SwitchService.cs` (`ProbeCoolerStateAsync`, `SyncFanToCoolingCameraAsync`), `Services/SwitchService.Sequencer.cs`, `Services/CameraService.cs` (`SetCoolerAsync`, `SyncCoolingFanAsync`), `OpenAstroAra.Test/CoolingFanInterlockBenchTest.cs`.

**Related:** #1076 (from the #1070 reviews), CHANGELOG [Unreleased]

---

### 2026-09-26 — per-switch reconnect: `POST /api/v1/equipment/switch/{id}/connect`

**Endpoint(s) or area:** `POST /api/v1/equipment/switch/{id}/connect` (new); the Switches panel card.

**Decision:** reconnect a KNOWN switch by its id from the discovery record the daemon already holds (`DisconnectAsync` keeps the entry as Disconnected). 202 + `OperationAccepted` when dispatched (idempotent when the switch is already Connecting/Connected, exactly like `/connect`); 404 when the id is unknown — removed via `DELETE /switch/{id}`, or never connected this daemon session — so the client falls back to Add switch. The card now shows Disconnect while the switch is connected or connecting and Connect otherwise (Disconnected / Error / unknown).

**Reasoning:** a card offered only Disconnect whatever its state, so a switch the user disconnected could not be reconnected from its card: the header Reconnect (`/switch/reconnect`) is deliberately offered only when EVERY switch is down (re-dispatching a live switch under a changed remembered endpoint can tear it down), and the only other path was re-picking the device through the discovery chooser. `SwitchDto` carries no host/port/https, so the client cannot rebuild a `/connect` body itself; adding those fields to the DTO was the alternative, but the daemon is the owner of the discovery record and a by-id route keeps the wire shape unchanged for older clients. No re-remember on this route: the entry was remembered by its first `/connect` and only `DELETE` forgets it.

**Spec ref:** `OpenAstroAra.Server/Endpoints/EquipmentEndpoints.cs` (switch group); `ISwitchService.ReconnectAsync`.

**Related:** `/switch/reconnect` (§52.1 manual reconnect, all remembered switches); `DELETE /switch/{id}` (§45 stuck-device removal).

---

### 2026-09-26 — remove a single-instance device: `DELETE /api/v1/equipment/{type}`

**Endpoint(s) or area:** `DELETE /api/v1/equipment/{camera|telescope|focuser|filterwheel|rotator|dome|observingconditions|safetymonitor|flatdevice}` (new); the shared `EquipmentConnectionCard` (every single-instance panel).

**Decision:** drop the service's retained device (the one it keeps after a disconnect so the status GET reports `state: disconnected` instead of 404) AND forget its remembered auto-connect entry. 204 (idempotent — nothing retained is still a 204); 409 while the device is Connecting/Connected, so a removal on live hardware is an explicit disconnect-then-remove, exactly like `DELETE /switch/{id}`. An Error device is removed directly (its state is published as Disconnected first, then dropped). The existing `DELETE …/remembered` keeps its store-only, never-409 semantics — the wizard's "None" slot relies on it while a device may still be live.

The card now keeps a known device's card while it is not live: name, state chip, a **Connect** icon (`POST …/reconnect`, no chooser) and a **Remove** icon (this route, confirmed first), with the chooser ("Connect…") still available to pick a different device. Disconnect (or Cancel while connecting) stays the only header action while live. The bare "nothing known" row (Reconnect + Connect…) is unchanged.

**Reasoning:** the Switch card gained Connect/Remove on its card (entry above); the maintainer asked for the same on every other device. Before this a disconnected camera/mount/etc. showed the anonymous "No X connected." row with a Reconnect button — the device's name vanished and there was no way to drop dead or replaced hardware short of a daemon restart. Clearing the retained record needs the service (only it holds the record), hence a per-service `ForgetAsync` behind one route rather than widening `/remembered`.

**Spec ref:** `OpenAstroAra.Server/Endpoints/EquipmentEndpoints.cs` (`RemoveDeviceAsync`); `I{Type}Service.ForgetAsync`.

**Related:** `DELETE /switch/{id}` (§45); `DELETE …/remembered` (§52.1); the per-switch `POST /switch/{id}/connect` entry above.

---

### 2026-09-29 — #1121 star-database status: `GET /api/v1/platesolve/database`

**Endpoint(s) or area:** `GET /api/v1/platesolve/database` (new, read-only); Settings → Plate solving.

**Decision:** report `{ configured_path, effective_path, file_count, databases, solver_path, solver_found }` for the active profile. `effective_path` is the index path when it holds files, else null: the same rule `ASTAPSolver` applies before passing `-d` (`AstapStarDatabase.EffectiveLocation`), so the panel says what a solve will actually use. `databases` lists the abbreviations read from ASTAP's file names (`d80_0101.1476` → `d80`). The client treats a 404 (a daemon older than this route), no connection or any other failure as "unknown", never as an error.

**Reasoning:** a fresh install that skipped the DEPLOY.md star-database step fails every solve with ASTAP exit 32, and only the daemon log said why. Folding this into `GET /profile/plate-solve` was the alternative, but that route round-trips a settings DTO the client PUTs back; a computed, file-system-backed status does not belong in it.

**Spec ref:** `OpenAstroAra.Server/Endpoints/PlateSolveEndpoints.cs` (`GetDatabaseStatus`); `PlateSolveDatabaseStatusDto`.

**Related:** §18.I of PORT_PLAYBOOK.md; #1094 (`-d` wiring); the `-D` selection in `AstapStarDatabase.Select`.

---

### 2026-09-29 — #1126 MoveAxis rate bands on the wire; pad bands clipped to the secondary's floor

**Endpoint(s) or area:** `GET /api/v1/equipment/telescope` (`capabilities` gains `move_axis_rate_bands_deg_per_sec`; `move_axis_rates_deg_per_sec` is now derived from the clipped bands); the client's speed-preset ladder.

**Decision:** `move_axis_rate_bands_deg_per_sec: [{ "min": number, "max": number }]` — the direction pad's rate bands (deg/s), ascending by `min`. Each is ~~one of the primary axis's AxisRates `[Min, Max]` bands clipped to the secondary axis's floor (its lowest `Min`) AND ceiling (its highest `Max`)~~ (since #1230, a non-empty intersection of a primary band with a secondary band — see the #1230 entry below); a discrete rate is a band with `min == max`, "any speed up to max" is a band with `min` 0. A thrown or honestly-empty secondary applies no clip; when nothing survives the clip the primary bands are published as-is (better a rate the secondary may snap than none). Empty when the mount reports no rates. `move_axis_rates_deg_per_sec` is kept as the legacy flattening of the same clipped bands to their positive endpoints (ascending, deduped) for clients that predate the bands. Client: the speed chips are built from the bands — every band discrete → the driver's steps verbatim (a single-rate mount gets one chip, which is the default); exactly one continuous band → the #1085 percentage ladder from its minimum up; several bands with a continuous one → the endpoints verbatim. The default chip is the middle option, which by construction lies inside a band. A daemon that sends only the endpoint list is read the old way (one rate = up to max, two = one band, three or more = steps).

**Reasoning:** the endpoint list cannot tell `(0, 6)` from `(6, 6)` (both flatten to `[6]`), so the client built percentage presets for a fixed-rate mount and defaulted to 10 % of max — more than `SnapUpBoundFactor` (4×) below the only rate, refused with 409: a dead pad on a fresh connect. Separately, #1064 capped the offered rates at the secondary's maximum but not its minimum, so a diagonal press at a rate the primary honours could be refused on the secondary; inside `[floor, ceiling]` the snap never throws (a gap between discrete steps snaps to the nearest edge), so clipping to both bounds is exactly the guarantee the pad needs (superseded by #1230: it stops the refusal but not the snap, see below). A nested `{min, max}` object rather than a `[min, max]` pair keeps the two ends self-describing on the wire.

**Spec ref:** `Contracts/EquipmentDtos.cs` (`TelescopeCapabilitiesDto.MoveAxisRateBandsDegPerSec`, `MoveAxisRateBandDto`), `Services/TelescopeService.cs` (`PadBandsFrom`, `BandDtosOf`, `EndpointsOf`), `client/…/lib/util/slew_rates.dart` (`SlewRateBand`, `buildSlewRateOptionsFromBands`, `defaultSlewRate`), `client/…/lib/models/mount_status.dart` (`MountCapabilities.axisRateBands` / `padRateBands`); tests in `TelescopeMoveAxisClampTest`, `slew_rates_test.dart`, `mount_status_test.dart`, `equipment_mount_panel_test.dart`.

**Related:** #1126 (follow-ups of #1087), #1064, #1085, CHANGELOG [Unreleased]

### 2026-10-06 — #1149 POST /platesolve/center: another target while one runs is 409

**Endpoint(s) or area:** `POST /api/v1/platesolve/center` (new 409 response); `IBatchJobService.Enqueue` gains an optional job identity.

**Decision:** a batch job may carry an identity (what it is for). The §65.5 one-live-job-per-type rule still joins a repeat enqueue to the running job when the identities match or either is null; a live job of the same type with a *different* identity raises `BatchJobConflictException` and the caller decides. The centering endpoint's identity is its target (`center:{ra:F6}h,{dec:F6}d`), so a second POST for the same coordinates returns the running job as before (202), and one for other coordinates returns `409 Conflict` (`title: center_in_progress`, detail naming the running job id and the cancel route) instead of silently joining and later reporting the wrong target as centred.

**Reasoning:** the #842 review: the single-flight join is right for an identical request and wrong for a different one; a 409 is the honest answer, and cancelling the running job is one call away.

**Spec ref:** `Services/IBatchJobService.cs` (`BatchJobConflictException`), `Services/InMemoryBatchJobService.cs`, `Endpoints/PlateSolveEndpoints.cs` (`CenterIdentity`); tests in `InMemoryBatchJobServiceIdentityTest`, `CenteringEndpointTest`. Also `CameraService.WithCapabilitiesForTest` (a test seam for the solve-path capability guards, `CameraServiceSolveCaptureTest`).

**Related:** #1149, #842, #1090, CHANGELOG [Unreleased]

### 2026-10-06 — #1215 plate-solve database status lists complete databases only; the settings PUT echoes what was stored

**Endpoint(s) or area:** `GET /api/v1/platesolve/database` (`databases` semantics; no shape change); `PUT /api/v1/profile/plate-solve` (response body).

**Decision:** `databases` lists the complete databases only: an abbreviation with fewer than two tile files (an interrupted download's orphan tile) is left out, unless its files carry ASTAP's single-file `.001` extension; `file_count` still counts every file on disk. The solver applies the same rule before naming a database with `-D`, and logs the incomplete ones once. The plate-solve settings PUT returns the settings the store holds after its write-path normalisation (a stock solver path — `/usr/bin/astap`, `/usr/bin/astap_cli` or `/opt/astap/astap_cli` — migrates to the bundled `/opt/openastroara/astap_cli`, #1136), not the request body as sent, so a client that adopts the echo shows the stored value.

**Reasoning:** the #1213 reviews: one orphan H18 tile next to a complete D80 got `-D h18` for narrow fields (ASTAP exit 33), and the Settings field kept showing a typed path the daemon had already rewritten.

**Spec ref:** `OpenAstroAra.PlateSolving/Solvers/AstapStarDatabase.cs` (`Scan`, `MinTileFiles`, `PartialDatabases`), `Endpoints/ProfileEndpoints.cs` (`PutPlateSolveSettings`), `Services/SolverPathMigration.cs` (`BootWarning`); tests in `AstapStarDatabaseTest`, `PlateSolveSettingsWiringTest`, `imaging_plate_solve_panel_test.dart`.

**Related:** #1215 (follow-ups of #1213), #1121, CHANGELOG [Unreleased]

### 2026-10-08 — #1311 polar alignment residual from guiding

> Superseded in part by the 2026-12-31 entry for #2524: the Dec pulses and the calibration rate are no longer part of the figure.

**Endpoint(s) or area:** new WS event `guider.pa_residual`; `GET /api/v1/equipment/guider` (`runtime.pa_residual`, nullable); new `GET /api/v1/equipment/guider/pa-residuals?sessionId=&limit=`.

**Decision:** each guided run (guiding started → stopped) is measured once, over its first 300 s of clean guiding (frames inside a dither settle or a guider pause are left out; a dither, settle, pause or lost star closes a segment and each segment gets its own intercept). The daemon rebuilds the uncorrected Dec motion as the Dec offset minus every Dec pulse already applied × the calibration's Dec rate (`get_calibration_data` yRate, read once per run), fits its slope, and reports `pa_error_min_arcmin = |drift ″/min| / (3600 ω)` ≈ 3.809 × drift. Payload (`PaResidualDto`): `{ id, status: measuring|done|unavailable, started_utc, completed_utc?, sample_seconds, target_seconds, frames, drift_arcsec_per_min?, pa_error_min_arcmin?, uncertainty_arcmin?, reliable?, hour_angle_hours?, dec_deg?, align_error_arcmin?, align_ended_utc?, session_id?, reason? }`. `measuring` is published at the start and every 30 s of sample; `done` once. `reason` on `unavailable`: `lock_shift` (comet tracking moves the star in Dec on purpose), `ao` (an adaptive-optics unit is connected, so the Dec corrections are AO steps, not mount pulses; checked with `get_current_equipment` at the run's start), `no_calibration`, `no_pixel_scale`, `no_fit`, `guiding_not_holding` (an axis ran away: 10 consecutive steps with the pulse pinned at its maximum and the distance growing), `settle_failed` (a settle ended in an error other than "Stopped capturing"), `mount_not_tracking` (the mount was not tracking when the run started); the first reason set is kept. `reliable` is false when the 1σ uncertainty (least squares, widened by the residuals' lag-1 autocorrelation) exceeds max(1′, half the value), or when the value less 2σ is more than 2′ above `align_error_arcmin` (#1731: a lower bound cannot exceed the total error Polar Align measured; Dec pulses eaten by lost motion read as drift, and under closed-loop guiding the share that reached the star cannot be fitted). Guiding that stops after 120 s of sample still reports; earlier, the measurement is dropped and the previous result is re-published (`{ status: "idle" }` when there is none); a run already reported `unavailable` stays so whenever guiding stops. `align_error_arcmin` is the newest Polar Align result with a measured error (complete, or stopped while adjusting) in the 12 h before. Hour angle and Dec are the mount's at the end. A `done` result is logged to the `pa_residuals` table with the running imaging session (`ActiveRunSessionRegistry.Current`); the list route returns rows newest first, `?sessionId=` narrows to one session, `limit` defaults to 20 (1–500).

**Reasoning:** plate-solve alignment gives the geometric error; the drift the guider actually fights also carries refraction, flexure and the mount's own slop, and a drift check costs minutes of setup. The guide stream already has it. The value is a LOWER BOUND: Dec drift at one hour angle sees only the component of the error across the star's hour circle, so the client says "≥". The Dec of the star does not enter: dδ/dt = ω ε sin θ (rotating the sky about a pole ε off the true one), so the 1 / cos δ in Barrett's formula, which PHD2's Guiding Assistant copies, is not applied; at Dec 45° it would read 41 % high.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1guider~1pa-residuals`; `Services/PaResidualEstimator.cs`, `Services/PaResidualTracker.cs`, `Services/GuiderService.PaResidual.cs`, `Services/SqlitePaResidualLog.cs`, `Services/SqlitePolarAlignmentLog.cs` (`GetLatestMeasuredAsync`), `Contracts/EquipmentDtos.cs` (`PaResidualDto`), `PHD2Guider.GetDecGuideRateAsync`; client `state/guider/pa_residual_state.dart`, `widgets/imaging/guiding_strip.dart`.

**Related:** #1311; tests `PaResidualEstimatorTest`, `PaResidualTrackerTest`, `SqlitePaResidualLogTest`, `GuiderFakeIntegrationTest.A_guided_run_reports_the_polar_alignment_residual_from_its_dec_drift`.

---

### 2026-10-13 — #1177 manual capture frame type

**Endpoint(s) or area:** `POST /api/v1/equipment/camera/exposure` (`ExposureRequestDto`): new optional `image_type`.

**Decision:** `image_type` ∈ {LIGHT, DARK, BIAS, FLAT, DARKFLAT}, case-insensitive; null/blank = LIGHT (the historical behaviour, unchanged for existing clients). It is written as the FITS `IMAGETYP`, mapped to the catalog frame type the sequencer path already uses (`DARKFLAT` → Dark), and DARK/BIAS start the Alpaca exposure with `light=false` so a shuttered camera stays dark. Any other value is an argument error → 422 before the connected check. `SNAPSHOT` is not accepted here: it is the Live tab's own kind.

**Reasoning:** manual capture was LIGHT-only by design; a REST calibration affordance was the one thing missing for scripted dark/bias/flat sets without a sequence.

**Spec ref:** `Contracts/EquipmentDtos.cs` (`ExposureRequestDto.ImageType`), `Services/CameraService.cs` (`NormalizeManualImageType`, `IsLightExposure`).

**Related:** #1177; tests `ManualCaptureImageTypeTest`.
### 2026-10-13 — #1175 server internal state (§66.7)

**Endpoint(s) or area:** new `GET /api/v1/server/internal-state` → `ServerInternalStateDto`.

**Decision:** `{ captured_utc, uptime_seconds, process: { working_set_bytes, managed_heap_bytes, heap_committed_bytes, gen0_collections, gen1_collections, gen2_collections, gc_pause_total_ms, cpu_percent?, thread_count, thread_pool_busy_workers, thread_pool_pending_work_items }, web_sockets: { open_connections, max_connections }, host: { processor_count, load_average1_min?, os_description, architecture, runtime_version } }`. Sampled on read from the runtime (no background sampler). `cpu_percent` is the process's share of one core's wall time since the previous read (400 = four cores flat out) and is null on the first read after boot; `load_average1_min` is Linux-only. `Cache-Control: no-store`. The §66.10 latency budget for `/healthz` and this route is a test that records the figures and gates only with `OPENASTROARA_PERF_GATE=1`.

**Reasoning:** the Stats "Pi performance" panel (removed 2026-12-17) was the one §66.7 item without a wire surface; a read-on-demand sample keeps the cost at zero when nobody looks, which is why the executor's own per-pool figures (still log-only) are not polled here.

**Spec ref:** `Services/ServerInternalStateService.cs`, `Endpoints/ServerStateEndpoints.cs`, `Contracts/ServerStateDtos.cs`; client `widgets/stats/pi_performance_section.dart` (removed 2026-12-17; Simple's System panel still reads it), `state/stats/server_internal_state_state.dart`.

**Related:** #1175; tests `ServerInternalStateTest`, `ServerInternalStateRouteTest`.

---

### 2026-10-13 — #1156 per-axis minimum move

**Endpoint(s) or area:** `GET/PUT /api/v1/profile/phd2` (`Phd2SettingsDto`): new optional `dec_minimum_move` (double, px).

**Decision:** `minimum_move` keeps its name and becomes the RA dead band; `dec_minimum_move` is Dec's. The DTO field is nullable with a null default: a profile.json written before the split deserializes to null and hydration uses the RA value for Dec, so an upgrade changes nothing on the wire until the user sets Dec. The client always sends both. The engine push sends `set_algo_param(ra, minMove)` and `set_algo_param(dec, minMove)` independently, each only when > 0.

**Reasoning:** Dec drifts slowly and most mounts have Dec backlash, so Dec wants a wider dead band than RA; one shared value forced a compromise on both axes.

**Spec ref:** `Contracts/ProfileDtos.cs` (`Phd2SettingsDto.DecMinimumMove`), `Services/StoreBackedProfileService.ApplyPhd2`, `PHD2Guider.GuiderEngineConfig.cs`; client `state/settings/phd2_settings_state.dart`, `settings/registry.dart` (`eq.guider.dec_minimum_move`).

**Related:** #1156; tests `PHD2GuiderEngineConfigTest.Build_pushes_each_axis_its_own_minimum_move`, `StoreBackedProfileServiceTest`.
### 2026-10-13 — #1156 guider profile lifecycle hooks + terminal status for guider 202s

**Endpoint(s) or area:** `POST /api/v1/profiles` (duplicate, no settings body) and `PUT /api/v1/profiles/{id}` (rename) gain guider-twin side effects; new WS event `guider.operation_complete`; `guider.dither_complete` (declared, never published) is now published.

**Decision:** a duplicate without a settings body clones the ACTIVE profile's twin under the new profile's name (`create_profile` with `copy_from`, `select=false`); a rename sends `rename_profile` for the twin under the old display name, then the legacy `ara-<slug>-<id8>` name, releasing and reconnecting the daemon's equipment only when that twin is the selected one — and only while the guider is Stopped (releasing it sends `stop_capture`, so a rename during a guided run is skipped and logged instead). Neither runs when another ARA profile still carries the old name (identically-named profiles share a twin) or when the new name maps to the same twin. Both are fire-and-forget and best-effort like the delete hook; the HTTP response never waits on the guider. Start/Stop/Dither over REST publish one `guider.operation_complete { operation_id, operation, ok, error? }` when the op ends; a dither (REST or sequencer) also publishes `guider.dither_complete { ok, operation_id?, error? }` where `ok` is the settle verdict (`PHD2Guider.LastSettleError`: the daemon's SettleDone error, or a timeout sentence when the failsafe gave up).

**Reasoning:** a rejected dither was indistinguishable from a success over a 202 and nothing published the declared dither event; a duplicated or renamed profile lost its calibration to a fresh blank twin while the old one lingered on the daemon.

**Spec ref:** `Endpoints/ProfilesEndpoints.cs`, `Services/GuiderService.ProfileLifecycle.cs` (`TryCloneAraGuiderProfileAsync`, `TryRenameAraGuiderProfileAsync`), `Services/GuiderService.cs` (`RunAndReportAsync`), `PHD2Guider.GuiderProfile.cs` (`CloneGuiderProfileAsync`, `RenameGuiderProfileAsync`), `Contracts/WsEvents/WsEventCatalog.cs`.

**Related:** #1156; tests `ProfilesEndpointsGuiderHooksTest`, `GuiderFakeIntegrationTest` (#1156 group).

---

### 2026-10-07 — #1299 Bahtinov mask focus readout; autofocus and sequence starts refused while it runs

**Endpoint(s) or area:** new `POST /api/v1/bahtinov-focus/start`, `POST …/stop`, `GET …/state`, `GET …/frame`; `POST /api/v1/equipment/focuser/autofocus` and `POST /api/v1/sequences/{id}/start` gain a 409.

**Decision:** `start {exposure_sec 0.05–30 (default 1), binning? 1–4 (default 1)}` → 202; 400 out of range; 409 already running, or the camera is busy (an autofocus run, or a Rig Occupancy routine that holds the main camera: a sequence that is not terminal, polar alignment or centering; the detail names it, e.g. "the camera is busy: polar alignment is running"). The loop captures through the §59 analysis seam and fits the mask pattern on the brightest star (locked to that star after the first fit; after 5 misses the lock falls back to the user's pick, or to the whole frame when there is none — see the 2026-10-16 entry). `state` → `BahtinovFocusStatusDto { active, state: idle|running|stopped|error, exposure_sec, binning, seq, started_utc, latest, recent[≤120], best_offset_px, zone_px, zone_from_optics, zone_um, focal_ratio, within_zone, error, consecutive_failures, has_frame, frame_seq }`; a sample is `{ seq, captured_utc, detected, problem: no_star|near_edge|no_pattern|null, offset_px, defocus_um, within_zone, star_x, star_y, peak_adu, overlay? }`, with `overlay { crop_size, lines[3] { role: outer|central, x1, y1, x2, y2, angle_deg }, intersection_x, intersection_y, spread_deg }` on `latest` only, in crop pixels. `offset_px` is the central spike's signed distance from the outer spikes' crossing; its sign convention is fixed by the session's first fit (which way that is on the focuser depends on the mask and the optical train, so the client gives advice relative to the user's last move). `defocus_um = offset × pixel size × binning × 3πN/4` (N = working focal ratio, reducer applied); `zone_um` is half the CFZ the autofocus step sizing uses (2.2 µm × N² / 2) and `zone_px` its offset equivalent, else a fixed 0.5 px when the profile lacks focal length, aperture or pixel size. A frame without a pattern is a sample, never an error; 3 consecutive capture faults end the readout in `error`. `frame` is the 256-px crop around the locked (or picked) star, with or without a fit, rendered with a sky-relative spike stretch, or the whole frame (stars ringed) when no star is locked — `frame_crop` says which (2026-10-16 entry); JPEG with `X-Frame-Seq`, 204 before one. No WebSocket events: the client polls, as for the guide-camera focus loop. While the readout is active, `POST /equipment/focuser/autofocus` and `POST /sequences/{id}/start` return 409 Problem `title: bahtinov_focus_active` (now the `reason` `bahtinov-focus-active`: see the 2026-12-25 #1847 entry).

**Reasoning:** the mask is on while the readout runs; a sweep through it fits diffraction spikes and a sequence would image through it. Refusing at the daemon makes that impossible from any client. The µm figure ignores the crossing angle's ±tan θ/2 term, whose sign depends on how the mask is cut (about ±15% for a typical mask); it is for "inside the zone or not", not for the micron.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1bahtinov-focus~1start` (…`~1stop`, `~1state`, `~1frame`); `Contracts/BahtinovFocusDtos.cs`, `Services/BahtinovFocusService.cs`, `OpenAstroAra.Image/ImageAnalysis/BahtinovAnalyzer.cs`, `Endpoints/BahtinovFocusEndpoints.cs`, `Program.cs` (`BahtinovOpticsFor`); client `widgets/focus/bahtinov_focus_card.dart`, `state/focus/bahtinov_focus_state.dart`.

**Related:** #1299; tests `BahtinovAnalyzerTest`, `BahtinovFocusServiceTest`, client `bahtinov_focus_card_test`, `bahtinov_focus_state_test`. Amended 2026-10-16 (star pick, cropped no-pattern picture, short-spike detector) — next entry.

---

### 2026-10-19 — Recent and saved targets live in the profile: `GET`/`PUT /api/v1/profile/saved-targets` (#1267 item 5)

**Endpoint(s) or area:** new profile section `saved_targets` → `SavedTargetsDto` `{targets: [{name, aliases[], ra_deg, dec_deg, source, saved_utc, typed_as_j_now}]}`, newest first. `GET` reads it; `PUT` replaces the whole list and echoes the canonical form; 422 for a blank or over-long name, a name with control characters, a non-finite or out-of-range position, an unknown `source` (`typed`, `index`, `cache`, `simbad`) or more than 200 entries. The daemon trims names, keeps one entry per name (case-insensitive, the newest), wraps RA into 0–360, trims and caps aliases at 32. Carried on profile select; kept in a share export (a target list is not rig-specific). A stored file is read leniently (a damaged entry is dropped, not the profile).

**Decision:** the client's recent targets moved from a per-device file to the profile, so a target prepared at home (typed by coordinates, or resolved by name through `/targets/resolve`) is on the list at the dark site on any client. The client keeps a local mirror per (server, profile) with the names the profile held at the last sync: with a server it merges the profile's list three ways against that base (a shared name takes the newer entry, the profile on a tie; an entry new on either side joins; a name forgotten on either side since the sync stays gone), pushes the result when it differs, and writes every change through `PUT`; without a server the last scope's mirror is the list and the next connect syncs. One rig's list never lands in another's profile.

**Reasoning:** issue #1267 part 5; the dark-site rule (offline-first) means the list must be usable with no server, and the profile is where per-rig preparation already lives (custom horizon, filters).

**Spec ref:** `OpenAstroAra.Server/Services/SavedTargetsValidator.cs`, `Endpoints/ProfileEndpoints.cs`; client `lib/services/custom_targets_service.dart`, `lib/state/sky_atlas/custom_targets_state.dart`, `lib/services/profile_api.dart`.

**Related:** #1267 (closes the issue with parts 2–4), #1272 (the coordinate entry); tests `SavedTargetsValidatorTest`, `SavedTargetsStoreTest`, client `custom_targets_state_test`, `custom_targets_service_test`.

---

### 2026-10-18 — Target search: `GET /api/v1/targets/resolve` (offline index, then Simbad through the daemon) (#1267)

**Endpoint(s) or area:** new `GET /api/v1/targets/resolve?name=` → `TargetResolveResponseDto` `{query, status, source, main_id, aliases[], ra_deg, dec_deg, object_type, magnitude, message}`. Always 200 for a usable name; 400 for a blank name, one over 128 characters or one with control characters. `status` is `resolved`, `not_found` or `offline`; `source` is `index`, `cache` or `simbad` (empty on a miss). Positions are J2000 degrees.

**Decision:** the daemon resolves a name in three steps and stops at the first answer. (1) The **offline index**: built lazily from the sky-data the Data Manager has installed — HYG's HIP / HD / HR / Gliese / Bayer / Flamsteed / proper / variable-star columns ("AB Cas" is HYG's `var=AB con=Cas`) and the OpenNGC-layout files' Messier / NGC / IC / Identifiers / Common names columns — keyed case-, space-, leading-zero- and Greek-spelling-insensitively; rebuilt when a catalog lands. No internet. (2) The **cache** of earlier Simbad answers in the catalog database (`target_resolutions`), so a name resolved at home is still there at the dark site. (3) **CDS Sesame** (`-oxpIF/SNV`, Simbad then NED then VizieR), 5 s and 1 MB bound, HTTPS, no redirects, DTDs off; a found object is cached, a miss is `not_found` and never cached, an unreachable service is `offline` with a "needs internet" message. The client calls only the daemon: over the SBC's hotspot the lookup works whenever the SBC has an uplink, and the client keeps no internet dependency (the standing planning-compute rule is not touched: this is a data lookup, not planning).

**Client:** the planetarium search box resolves its local catalogs first as before; a miss asks the daemon. A resolved name the bundle already lists (by its main identifier or any alias, exact designation match) is that bundled row: the map pans to it (a `goto` carrying the row's name), no dialog (#1267 item 4, PR #1404). Any other resolved name opens the target dialog filled with the main identifier, the J2000 position and a provenance line (source, type, magnitude, aliases), from which it is framed or added to the plan like any catalog target. A `not_found` / `offline` answer falls through to the planetarium's own engine search with the daemon's reason in a snackbar.

**Reasoning:** issue #1267 part 2/3: a star such as AB Cas (HIP 12235, TYC 4320-505-1, …) could not be found by any of its names, and an online-only resolver would be a defect at the dark site (offline-first).

**Spec ref:** `OpenAstroAra.Server/Services/TargetNameIndex.cs`, `SesameClient.cs`, `TargetResolverService.cs`, `Endpoints/TargetEndpoints.cs`; client `lib/services/target_resolve_api.dart`, `lib/widgets/sky_atlas/custom_target_dialog.dart`.

**Related:** #1267 (parts 4 and 5, one row per object and profile-backed saved targets, follow separately), playbook §36.8; tests `TargetNameIndexTest`, `SesameClientTest`, `TargetResolverServiceTest`, `TargetEndpointsTest`, client `target_resolve_api_test`, `custom_target_dialog_test`.

---

### 2026-10-18 — Every device's Alpaca identity is re-read on connect and before a run; a swap is re-pinned, not refused (#1362)

**Endpoint(s) or area:** new read-only `GET /api/v1/profile/equipment-identity` (`equipment_identity` profile section: the last-seen `unique_id`, `name` and `seen_utc` per gear slot `camera`, `guidecamera`, `telescope`, `focuser`, `filterwheel`, `rotator`, `dome`, `switch`, `safetymonitor`, `observingconditions`, `covercalibrator`). `POST /api/v1/sequences/{id}/start` re-reads every connected device's identity before starting. `POST /guider/profile/push`'s #1308 refusal narrows (below).

**Decision:** on every Connected transition the daemon reads that device's `UniqueID` from its server's `configureddevices` and compares it with the slot's stored one. A first sighting is recorded quietly. A different id posts an Equipment inbox notice ("Guide camera changed: A → B", with what to re-check) and clears the calibrations measured through the old device: camera → focus, tracking and sky-model calibrations; focuser → focus; mount → tracking and the guider's calibration; guide camera → dark library / defect map `valid: false` and the guider's calibration. An unreachable management API, a server that does not list the device, or a blank id leaves the profile as it is. The section is carried on profile select, reset on profile create from the live store, and stripped from a share export.

**Supersedes part of 2026-10-11 #1308:** "a pinned camera at another number or missing is refused (422)" now reads: a pinned camera **at another number** is refused (it moved; the user picks again), and so is one whose number **nothing answers at**; a pinned camera that is gone while a **different, non-main camera answers at its number** is a swap and is **not** refused — the push goes ahead, and the connect-time reconcile re-pins the slot's camera, re-reads its pixel size and tells the user. The main-camera refusal stands unchanged.

**Reasoning:** 2026-10-15 a QHY5III585M replaced the guide camera in the same slot; the profile kept 3.75 µm and an empty pin because the wizard was never re-run. The wizard's autofill is a one-off; the driver's facts have to be re-read each time the gear comes up, and the one thing the driver cannot tell us (focal length, offsets, backlash) is what the notice asks the user to check.

**Spec ref:** `OpenAstroAra.Server/Services/EquipmentIdentityReconciler.cs`, `EquipmentIdentityReconcile.cs` (pure decision + invalidation advice), `GuiderService.CameraReconcile.cs`, `GuiderCameraPinCheck.cs` (`IsMainCamera`), `EquipmentEventPublisher.Transition`.

**Related:** #1362, #1391 (the guide-camera half), #1308; tests `EquipmentIdentityReconcilerTest`, `EquipmentIdentityStoreTest`, `GuiderCameraReconcileTest`, `GuiderCameraPinCheckTest`.

---

### 2026-10-16 — No storage disk, no run: `POST /sequences/{id}/start` refuses without one (#1374)

**Endpoint(s) or area:** `POST /api/v1/sequences/{id}/start` gains a second 409.

**Decision:** when the save directory sits under the store mount (`/media/openastroara`) and nothing is mounted there, or the save volume is critically low under an `OnDiskSpaceCritical` policy of `abort` or `pause`, the start answers 409 Problem `title: store_unavailable` (now the `reason` `storage-unavailable` or `storage-full`: see the 2026-12-25 #1847 entry) with `detail` in words for the user ("No storage disk: nothing is mounted at …"). The client shows that text in a dialog with a jump to Options → Storage. A host whose mount table cannot be read (no `/proc`) never refuses. Mid-run, a sequence capture into an ejected store parks the run `paused_awaiting_user` (Resume retakes the frame) instead of failing it, and a failed, skipped or disabled exposure no longer counts toward Dither or Autofocus after N exposures.

**Reasoning:** 2026-10-16 the store drive fell off mid-run; every frame was refused at once by the §29 pre-capture check, the run carried on under ContinueOnError, and each refused frame still fired the dither — half an hour of "settling" with nothing saved. Asking the same question once before the run (and stopping when it turns false) costs nothing and tells the user while they are still at the rig.

**Spec ref:** `OpenAstroAra.Server/Endpoints/SequenceEndpoints.cs` (`StartSequenceAsync`), `ICameraService.StoreRefusal`, `OpenAstroAra.Core/Model/StoreUnavailableException.cs`, `TakeExposure.Execute`, `ItemUtility.ExposureTaken`.

**Related:** #1374; tests `NoStorageDiskTest`, client `sequencer_run_controls_test`. The auto-flats run started at the end of a session goes through `StartAsync` directly, not the endpoint, so it meets the mid-run pause rather than the start refusal.

---

### 2026-10-17 — The Guiding Assistant from Ara (#1364 item 4)

**Endpoint(s) or area:** new `GET /api/v1/equipment/guider/live/assistant`, `POST …/live/assistant/start`, `POST …/live/assistant/stop`, `POST …/live/assistant/apply`; WS `guider.event` gains kinds `guiding_assistant_progress` and `guiding_assistant_done` (payload `state`, `error?`).

**Decision:** PHD2's Guiding Assistant runs headless in openastro-guider (#83: `guiding_assistant_start/stop/get_status/apply`); Ara drives it through the daemon, never client → guider (§63.20). `GET …/assistant` is always 200 with `GuidingAssistantStatusDto { connected, state, duration_sec?, measure_backlash?, elapsed_sec?, samples?, pixel_scale?, ra_drift_px_min?, dec_drift_px_min?, ra_rms_px?, dec_rms_px?, high_freq_rms_px?, ra_peak_px?, dec_peak_px?, ra_peak_peak_px?, ra_max_drift_px_sec?, snr?, star_mass?, polar_align_error_arcmin?, polar_align_error_is_lower_bound?, backlash_status?, backlash_result?, backlash_ms?, backlash_sigma_ms?, backlash_px?, recommendations?, error? }` — `state` is `idle` | `measuring` | `measuring_backlash` | `done` | `failed`; a figure the guider left out (idle; fewer than two samples; no backlash test) is null, never 0; `connected` is false (state `idle`) with no guider **or a guider that does not answer the method** (an older build), so the client says "not available" rather than "ready". `recommendations { min_move_ra_px?, min_move_dec_px?, min_move_seeing_based?, exposure_sec?, exposure_max_sec?, drift_limiting_exposure_sec?, dec_backlash_ms?, dec_guide_mode?, dec_algorithm?, messages[{id, text}] }` is present once `done` (every figure optional: the guider leaves out what it did not measure). `POST …/start { duration_sec?, measure_backlash }` (duration 10–3600, null = the guider's 120 s default, sent as `duration_s` only when given) and `POST …/stop` answer the status they leave the guider in (200); `POST …/apply { which[] }` writes the named recommendations (`exposure`, `min_move_ra`, `min_move_dec`, `dec_backlash`, `dec_guide_mode`, `dec_algorithm`) to the guider's current profile and answers `{ applied[] }`. Refusals: 409 no guider; 400 a duration out of range or an empty `which`; 422 the guider refused, in its own words (no star selected, not calibrated, already running, a polar-alignment tool holding the star, dark build). The two WS kinds tell a client to re-read the status; the figures are never duplicated on the wire.

**Reasoning:** the epic's last item: the measurement behind PHD2's min-move / exposure / backlash advice was reachable only from a desktop dialog; with the guider's headless RPC in place, Ara is the only screen needed.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1guider~1live~1assistant` (…`~1start`, `~1stop`, `~1apply`); `Contracts/EquipmentDtos.cs` (`GuidingAssistantStatusDto`, `GuidingAssistantRecommendationsDto`, `GuidingAssistantStartRequestDto`, `GuidingAssistantApplyRequestDto`), `Services/GuiderLiveService.cs` (`MapGuidingAssistant`), `Equipment/MyGuider/PHD2/PHD2Guider.GuidingAssistant.cs`, `PHD2Methods.GuidingAssistant.cs`; client `widgets/imaging/guiding_assistant_dialog.dart`, `state/guider/guiding_assistant_state.dart`, `models/guiding_assistant.dart`.

**Related:** #1364, openastro-guider #83; tests `GuiderLiveServiceTest` (mapping, refusals without a guider), `GuiderLiveFakeIntegrationTest` (the four methods over the wire, named params, 400/422, a silent older guider), `PHD2GuiderMarkerEventTest`, `GuiderStepPayloadTest`; client `guiding_assistant_dialog_test`, `guiding_assistant_test`.

---

### 2026-10-16 — The guider's graph history for a client that connects mid-session (#1364 item 5)

**Endpoint(s) or area:** new `GET /api/v1/equipment/guider/history?max_points=` (`GuiderHistoryDto`).

**Decision:** always 200: `{connected, steps[{age_sec, ra_raw_px?, dec_raw_px?, ra_arcsec?, dec_arcsec?, ra_duration_ms, dec_duration_ms, pixel_scale_arcsec?, snr?, star_mass?}]}`, oldest first, from the guider's own graph history (`get_guide_history`). `max_points` (snake-case query name) is 1–400, default 400; a value outside that range is clamped into it, not refused. The step fields match `guider.step` (pulse durations negative = East / South). `age_sec` is how long ago the step was taken, measured on the daemon's clock — the guider's own when they run on the same host, as on the SBC (a remote guider whose clock differs skews the ages) — so a client places history on its own time axis without the SBC's and the client's clocks having to agree; a point without a plausible Unix-millisecond stamp (an older guider build) is spaced 2 s back from the newest. `connected` false or no history → `steps` empty. The client fills an empty guiding graph from it at start-up and when the guider connects, once, never over live steps.

**Reasoning:** a client that connects (or reconnects) mid-run started with an empty graph and no RMS for minutes, though the guider had the whole session.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1guider~1history`; `Contracts/EquipmentDtos.cs` (`GuiderHistoryDto`, `GuiderHistoryStepDto`), `Endpoints/EquipmentEndpoints.cs` (`GetGuiderHistoryAsync`), `Services/GuiderLiveService.cs` (`GetHistoryAsync`, `MapHistory`), `Equipment/MyGuider/PHD2/PHD2Guider.LiveView.cs` (`GetGuideHistoryAsync`); client `state/guider/guide_step_state.dart` (`seedFromHistory`, `historySteps`).

**Related:** #1364; tests `GuiderLiveServiceTest` (`History_maps_to_guide_steps_with_ages_and_signed_pulses`), `GuiderLiveFakeIntegrationTest` (over the wire, silent refusal), `EquipmentEndpointsGuiderHistoryTest` (the `max_points` binding over HTTP), client `guide_step_history_test`.

---

### 2026-10-16 — One guider state everywhere: `looping`, `star_selected`, `settling` (#1364 item 6)

**Endpoint(s) or area:** `GET /api/v1/equipment/guider` — `runtime.state` (`GuiderStateDto.State`).

**Decision:** `runtime.state` is one of `stopped` | `looping` | `star_selected` | `calibrating` | `guiding` | `settling` | `paused` | `star_lost` | `assistant`. `assistant` (2026-10-18) is what Guiding, Looping or Selected read while the Guiding Assistant measures (PHD2 says "Guiding" with corrections off): no polar-alignment residual is measured and the lost-star watch stands down for the run; the flag follows the assistant RPCs and the guider's own Progress/Done events. `looping` (exposures looping, no star chosen) and `star_selected` (looping with a star chosen) used to read `stopped`; `settling` is `guiding` while the guider settles after a dither or a start. `dithering`, listed before, was never sent and still is not. A token a client does not know is read as an unknown phase — the Ara client shows *Unknown* (the guiding strip, *connected*) — never as `stopped`. Clients use one wording for every phase (the Live strip in lower case, the guider Settings page's connection card and the Sequence tab) and, while `calibrating`, append the leg from `calibration_*`.

**Reasoning:** field night 2026-10-16: the strip said "stopped" while the guide camera was looping (and refused a single frame for guide-camera focus), and the Run tab said nothing while the guider calibrated for five minutes.

**Spec ref:** `Services/GuiderService.cs` (`MapGuidingState`), `Contracts/EquipmentDtos.cs` (`GuiderStateDto`); client `models/guider_status.dart` (`GuiderRuntimeState`, `guiderRuntimeText`, `runtimeSummary`), `widgets/sequencer/run_dashboard_band.dart` (`RunGuiderLine`), `widgets/imaging/guiding_strip.dart`.

**Related:** #1364; tests `GuiderServiceTest` (`Every_guider_phase_has_its_own_state_token`), client `guider_status_test`, `run_guider_line_test`.

---

### 2026-10-16 — Every guider setting from Ara, kept in the profile (`/api/v1/profile/guider-advanced`) (#1364 item 3)

**Endpoint(s) or area:** new `GET`/`PUT /api/v1/profile/guider-advanced` (`GuiderAdvancedSettingsDto`), profile JSON `guider_advanced`; new `GET /api/v1/equipment/guider/advanced` (`GuiderAdvancedViewDto`); the guider push (`POST /api/v1/equipment/guider/profile/push`, both scopes, and the connect-time push) carries the section; profile select and clone (`ProfileStoreSnapshot`) now carry `unguided` and `guider_advanced`.

**Decision:** the guider's settings beyond Tune Guiding become a profile section with every field optional — null keeps the guider's own value, so a profile never overwrites a setting it did not set (one exception, 2026-11-05: `multi_star_enabled` null means on, `GuiderAdvancedSettingsMapping.ToEngine`): `{multi_star_enabled, fast_recenter, tolerate_jumps, tolerate_jumps_threshold_px, min_star_hfd, max_star_hfd, min_star_snr, mass_change_threshold_enabled, mass_change_threshold, search_region_px, auto_exposure_min_ms, auto_exposure_max_ms, auto_exposure_target_snr, noise_reduction ("None" | "2x2 Mean" | "3x3 Median"), use_subframes, max_ra_duration_ms, max_dec_duration_ms, backlash_enabled, backlash_pulse_ms, backlash_floor_ms, backlash_ceiling_ms, assume_orthogonal, stop_guiding_when_slewing, cal_flip_requires_dec_flip, variable_delay_enabled, variable_delay_short_s, variable_delay_long_s, dither_scale_factor, dither_ra_only, ra_algorithm, dec_algorithm}`. It is kept apart from `phd2` so a client that PUTs that section without these fields cannot wipe them. A PUT replaces the whole section: a field left out of the body is cleared to null (back to the guider's own value), so a client sends every field it wants kept — GET, change, PUT. The PUT validates at the write boundary (400) with the guider's own ranges: every set number positive except the max RA/Dec pulse (0–1,000,000 ms; 0 = no correction on that axis) (superseded by #1748: a variable delay may be 0, and more limits apply, see the 2026-11-09 entry), the backlash pulse 20–8000 ms, backlash on only with a pulse width (2026-10-18: an enable alone made the guider refuse the whole group on every push), min ≤ max for HFD, auto exposure, backlash and the variable delay (superseded by #1748: HFD is strictly min < max, and backlash is floor ≤ pulse ≤ ceiling, see the 2026-11-09 entry), a known noise method, the variable delay as all three values or none, algorithm names non-blank (trimmed) (superseded by #1748: a fixed list per axis, see the 2026-11-09 entry). Only set keys reach the guider, grouped as its setters take them (a profile saved before the backlash rule, on with no pulse, skips `set_backlash_comp` with a warning in the log so the other groups still land; superseded by #1748: the group is left out and listed in `not_applied`, see the 2026-11-09 entry) (`set_guider_options`, `set_star_detection`, `set_auto_exposure`, `set_noise_reduction`, `set_use_subframes`, `set_guide_limits`, `set_backlash_comp`, `set_mount_options`, `set_variable_delay_settings`, `set_dither_settings`, `set_algo` per axis) on the tuning push — guiding continues; `set_algo` goes before Tune Guiding's `set_algo_param` aggression (superseded by #1748: the name and scale are resolved per algorithm, see the 2026-11-09 entry) / minimum move, so those land on the newly chosen algorithm rather than on the one it replaces; `multi_star_enabled` rides `set_profile_setup`, which the guider accepts only with its equipment disconnected, so it goes with the connect-time and full push and, for an already connected guider, with `POST /equipment/guider/multi-star/apply` (2026-11-05). `GET /equipment/guider/advanced` is always 200: `{connected, current: GuiderAdvancedSettingsDto (the guider's values now, null where it did not answer), ra_algorithms[], dec_algorithms[]}` (superseded by #1748: it also returns `not_applied`, see the 2026-11-09 entry); its reads all run in parallel and a refused one posts no inbox error. Profile select and clone previously skipped `unguided` (#1264), so selecting a profile kept the previous rig's unguided values; both sections now follow the profile, and a profile without them reads the defaults (all-null for `guider_advanced`).

**Reasoning:** field night 2026-10-16: multi-star, star detection and the algorithms were reachable only on the guider's own page; the epic (#1364) puts the guider inside Ara, and the values belong to the rig, so they live in its profile.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1profile~1guider-advanced`, `…~1equipment~1guider~1advanced`; `Contracts/ProfileDtos.cs` (`GuiderAdvancedSettingsDto`), `Contracts/EquipmentDtos.cs` (`GuiderAdvancedViewDto`), `Services/GuiderAdvancedSettingsMapping.cs`, `Services/ProfileStoreSnapshot.cs`, `Endpoints/ProfileEndpoints.cs`, `Equipment/MyGuider/PHD2/PHD2Guider.AdvancedSettings.cs`, `PHD2Guider.GuiderEngineConfig.cs`; client `widgets/imaging/guider_advanced_dialog.dart`, `models/guider_advanced_settings.dart`, `services/guider_advanced_api.dart`.

**Related:** #1364, #1264; tests `GuiderAdvancedSettingsTest`, `ProfileStoreNullSectionTest` (`Unguided_and_guider_advanced_follow_the_profile_through_select`), client `guider_advanced_dialog_test`.

---

### 2026-10-16 — Guider calibration in Ara: step plot, stored result, verdict, clear (#1364 item 2)

**Endpoint(s) or area:** new `GET /api/v1/equipment/guider/live/calibration`, `POST …/live/calibration/clear`; WS `guider.event` kind `calibrating` gains `dx_px`, `dy_px`.

**Decision:** `GET …/live/calibration` is always 200 with `GuiderCalibrationViewDto { connected, run_state, steps[{direction, step, dx, dy, dist}], error?, data?, verdict, verdict_reason? }`. `run_state` is this session's calibration run: `none` | `running` | `complete` | `failed`; `steps` are every `Calibrating` event of the run (the star's displacement from the leg's start, guide px — PHD2's calibration plot; a step where the guider sent no `dx`/`dy` is left out of `steps`, and `guider.event` omits `dx_px`/`dy_px` for it), kept after completion and cleared when the next calibration starts; a run that stops before it finishes (loop stopped, guiding stopped, guider link lost — the guider sends no `CalibrationFailed` for these) ends `failed` with the reason in `error`. `data` is the guider's stored calibration (`get_calibration_data`): `calibrated`, `x_angle_deg`, `y_angle_deg`, `x_rate_px_per_sec`, `y_rate_px_per_sec`, `x_parity`, `y_parity`, `declination_deg`, and `orthogonality_error_deg` (how far the axes are from 90° apart); null when the guider does not answer. `verdict`: `redo` when the run failed (the reason adds that an earlier stored calibration stays in use, when the guider still holds one) or nothing is stored; `check` while running, when the axes are more than 10° from square, or when the Dec rate is more than 2× off the RA rate corrected for declination (checked only when the declination is known and within ±80°, where the cos(dec) correction is trustworthy); `good` otherwise — `verdict_reason` says why. `connected` false → `run_state` `none`, `verdict` `redo`. `POST …/clear` drops the stored calibration (`clear_calibration Mount`) so the next guide start calibrates, and resets the run (`none`, no steps): 204; 409 no guider; 422 the guider refused.

**Reasoning:** field night 2026-10-16: a five-minute calibration ran with nothing in Ara to show it, and no way to judge or redo the result without the guider's page.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1guider~1live~1calibration` (…`~1clear`); `Contracts/EquipmentDtos.cs` (`GuiderCalibrationViewDto`, `GuiderCalibrationStepDto`, `GuiderCalibrationDataDto`), `Services/GuiderLiveService.cs` (`GetCalibrationAsync`, `Judge`, `ToDto`), `Equipment/MyGuider/PHD2/PHD2Guider.Calibration.cs`, `PHD2Guider.cs` (`CalibrationRun`); client `widgets/imaging/guide_calibration_panel.dart`, `models/guider_calibration_view.dart`.

**Related:** #1364; tests `GuiderLiveServiceTest` (verdict, orthogonality), `PHD2GuiderMarkerEventTest` (run bookkeeping), client `guide_camera_panel_test`.

---

### 2026-10-16 — Live guide-camera view: the guider's picture, locked star, stars, star pick (#1364 item 1)

**Endpoint(s) or area:** new `GET /api/v1/equipment/guider/live`, `GET …/live/frame`, `POST …/live/loop`, `POST …/live/stop`, `POST …/live/select {x, y}`, `POST …/live/deselect`.

**Decision:** `GET …/live` is always 200 with `GuiderLiveDto { connected, app_state, frame_width?, frame_height?, lock_x?, lock_y?, search_region?, snr?, star_mass?, multi_star_enabled?, stars[{x, y, snr?, mass?, hfd?}], has_frame }`: `connected` false with nulls and no stars when no guider is connected; `app_state` is the guider's own phase (`Stopped` | `Looping` | `Selected` | `Calibrating` | `Guiding` | `LostLock` | `Paused`); coordinates are guide-camera pixels; `snr`/`star_mass` are the last guide frame's while `app_state` is `Guiding`, and the chosen star's own detected centroid (the one under the lock position, within the search region) while it is `Selected` (2026-10-18: a tap shows an SNR at once); null in every other state; `stars` are the guider's detected stars, brightest first, at most 12. Each field is read best-effort: one the guider refuses (no camera, no image yet) is null — never an inbox notification or an Error log line, since the dialog polls it — and the rest still answer. `GET …/live/frame` is the guider's own live JPEG fetched daemon-side (the client never talks to the guider, §63.20) — 204 until it has one, and 204 when the fetch fails or takes over 5 s (never a 500). The five reads behind `GET …/live` run in parallel. `loop` connects the guider's camera and mount first when they are not, then starts looping exposures; `stop` stops looping or guiding; `select {x, y}` locks the guider on the star nearest that guide-pixel position (`set_lock_position`, exact = false); `deselect` drops the star. Each action: 204; 409 when no guider is connected; 400 for a negative or non-finite position, or one outside the frame once the guider reports its frame size (without a size the guider judges the position); 422 when the guider refuses (no image, no star near the tap, could not connect its equipment).

**Reasoning:** field night 2026-10-16: choosing a guide star, watching it and seeing what the guider was doing all meant opening the guider's own web page; the epic (#1364) makes the guider part of Ara.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1guider~1live` (…`~1frame`, `~1loop`, `~1stop`, `~1select`, `~1deselect`); `Contracts/EquipmentDtos.cs` (`GuiderLiveDto`, `GuiderLiveStarDto`, `GuiderLiveSelectRequestDto`), `Services/GuiderLiveService.cs`, `Endpoints/EquipmentEndpoints.cs` (`GuiderLiveActionAsync`), `Equipment/MyGuider/PHD2/PHD2Guider.LiveView.cs`; client `widgets/imaging/guide_camera_panel.dart`, `state/guider/guider_live_state.dart`, `services/guider_live_api.dart`, `models/guider_live.dart`.

**Related:** #1364; tests `GuiderLiveServiceTest`, client `guide_camera_panel_test`.

---

### 2026-10-16 — Bahtinov star pick, cropped picture while locked, short-spike detector; guider calibration leg

**Endpoint(s) or area:** new `POST /api/v1/bahtinov-focus/pick {x, y}` and `DELETE …/pick`; `GET …/state` gains `frame_width`, `frame_height`, `frame_crop {left, top, size}?`, `pick_x?`, `pick_y?`; `GET …/frame` semantics; `GET /api/v1/equipment/guider` runtime gains `calibration_direction?`, `calibration_step?`, `calibration_distance_px?`; WS `guider.event` gains kind `calibrating`.

**Decision:** `pick {x, y}` in (binned) frame pixels locks the readout on that star → 204; 400 when `x` or `y` is negative or, once a frame has been analysed, outside `frame_width × frame_height`; allowed while idle (Start clears the pick). A picked star keeps its lock through misses (the lock falls back to the pick, never to the whole frame — unless the pick, made before the session's first frame, lies outside it: it is then dropped and the whole frame searched), is searched in a 32-px window (a brighter neighbour inside the default 96-px window would otherwise take the lock), and the crop is centred on the brightest star near the pick. `DELETE …/pick` → 204 forgets it. `GET …/frame` is the 256-px crop around the locked or picked star whenever there is one — with or without a fitted pattern, rendered with a sky-relative asinh stretch so faint spike arms show — and the whole frame (stars ringed) only when nothing is locked; `frame_crop` says which part of the frame the picture covers (absent = whole frame). Other stars inside the crop are masked out of the fit. The detector scores signed, radius-weighted line integrals and accepts a spike at ≥ 4 noise sigmas (MAD over all angles) with ≥ 12° between spikes, so a short-spike pattern on a small image scale (2.4″/px: spikes ~30 px, below the per-pixel noise beyond r ≈ 40 px) still fits. While the guider calibrates, its runtime carries the leg (`West`/`East`/`North`/`South`…), step and distance (px), null outside `calibrating` (cleared on `CalibrationComplete`, `CalibrationFailed`, `GuidingStopped`, `LoopingExposuresStopped`), and `guider.event` publishes `calibrating {direction, frame = step, distance_px}` once per step.

**Reasoning:** field night 2026-10-16: at 2.4″/px the mask pattern was a few dozen pixels across and the previous detector (per-pixel 2σ threshold, 3× median) found nothing all night; the whole-frame picture (3856 px into ~1000) made the spikes invisible; a tap on the shrunken frame lands tens of pixels off, hence the snap to the nearest bright star; the guider's own page said "guiding" during a five-minute calibration while the client said nothing.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1bahtinov-focus~1pick`; `Contracts/BahtinovFocusDtos.cs` (`BahtinovPickRequestDto`, `BahtinovFrameCropDto`), `Services/BahtinovFocusService.cs` (`Pick`, `ClearPick`, `CropAround`, `StretchSpikes`), `OpenAstroAra.Image/ImageAnalysis/BahtinovAnalyzer.cs` (`MinStrength`, `PickedSearchRadius`, `OtherStars`), `Endpoints/BahtinovFocusEndpoints.cs`; `Contracts/EquipmentDtos.cs` (`GuiderStateDto.Calibration*`), `Contracts/WsEvents/WsEventCatalog.cs`, `Equipment/MyGuider/PHD2/PhdEvents/PhdEventCalibrating.cs`; client `widgets/focus/bahtinov_focus_card.dart` (`tapToFramePixel`), `models/bahtinov_focus.dart` (`steady`), `models/guider_status.dart` (`calibrationText`).

**Related:** #1362, #1363, #1364; tests `BahtinovRealFrameTest` (fixture `fixtures/bahtinov-redcat51-2s-256.u16`), `BahtinovFocusServiceTest`, `PHD2GuiderMarkerEventTest`, `GuiderStepPayloadTest`, client `bahtinov_frame_pick_test`, `guider_status_test`.

---

### 2026-10-07 — #1298 manual filter wheel: hand-swap prompt, installed report, swap cancel

**Endpoint(s) or area:** `GET /api/v1/equipment/discover/filterwheel` (always lists the manual wheel); `GET /api/v1/equipment/filterwheel` (`manual`, `runtime.pending_slot`, `runtime.state = "awaiting_user"`); new `POST /api/v1/equipment/filterwheel/installed` and `POST /api/v1/equipment/filterwheel/swap/cancel`; new WS event `equipment.filter_wheel.manual_swap`.

**Decision:**
- Filter-wheel discovery always ends with the driverless manual wheel (`unique_id: "ara-manual-filter-wheel"`), whether or not any Alpaca wheel answers, so it can be chosen offline. Connecting it selects the manual wheel behind the same `/equipment/filterwheel` routes; its slots are the profile's filter labels.
- `FilterWheelDto` gains `manual` (default `false`). `FilterWheelStateDto` gains `pending_slot` (default null) and the state `awaiting_user`: a change was requested and the user has not yet reported that filter installed. A manual change waits with no time limit.
- `POST /filterwheel/installed` `{ "position": n }` records slot `n` as installed and resolves a pending change to it: `204`; out-of-range slot `400`; another wheel selected `409 not_manual_filter_wheel` (now the `reason` `not-manual-filter-wheel`: see the 2026-12-26 #1847 entry); manual wheel not connected `409`. The slot is remembered across daemon restarts (`manual-filter-wheel.json` in the profile directory).
- `POST /filterwheel/swap/cancel` drops a standing prompt, failing a waiting change: `204` (also when nothing was pending); not the manual wheel `409 not_manual_filter_wheel` (now the `reason` `not-manual-filter-wheel`).
- `equipment.filter_wheel.manual_swap` payload: `{ device_type: "filterwheel", pending_slot, pending_name, current_slot, current_name }`. `pending_slot` set = a prompt was raised; null = resolved or cancelled. Clients show or drop the "install the X filter" prompt and re-read the wheel. The prompt also goes out as a §46 notification.

**Reasoning:** a filter drawer has no driver, so Ara has to ask for each swap and trust the user's answer. Putting the manual wheel in discovery and behind the existing routes keeps the chooser, the sequencer's `SwitchFilter` and the Imaging tab unchanged.

**Spec ref:** `Services/ManualFilterWheelService.cs`, `Services/FilterWheelRouter.cs`, `Services/ManualDeviceDiscoveryService.cs`, `Endpoints/EquipmentEndpoints.cs` (`ReportFilterInstalledAsync`, `CancelManualSwapAsync`), `Services/EquipmentEventPublisher.cs` (`ManualFilterSwap`), `Contracts/EquipmentDtos.cs`; tests in `ManualFilterWheelServiceTest`, `EquipmentEndpointsFilterWheelTest`.

**Related:** #1298, PR #1303, CHANGELOG [Unreleased]

### 2026-10-05 — #1230 pad bands are the primary∩secondary intersections; re-published once a late axis answers

**Endpoint(s) or area:** `GET /api/v1/equipment/telescope` (`capabilities.move_axis_rate_bands_deg_per_sec` and the derived `move_axis_rates_deg_per_sec`; no shape change).

**Decision:** each published band is a non-empty intersection of one primary-axis AxisRates band with one secondary-axis band, ascending by `min` (ties by `max`), deduped. A continuous primary `(0.002, 4.0)` over a discrete secondary `(0.002),(0.008),(0.033),(1–4)` publishes the four secondary steps, not `(0.002, 4.0)`. A thrown or honestly-empty secondary still applies no clip; when no intersection is non-empty (two discrete ladders with no step in common) the #1126 `[floor, ceiling]` clip is published instead (inside that window the secondary snaps but never refuses), and only when that is empty too are the primary bands published as-is (better a rate the secondary may snap than none). `move_axis_rates_deg_per_sec` is the endpoints of the same intersections. Separately, the capabilities are built on the first refresh pass whose reads answer; if the secondary's AxisRates threw on that pass, both rate lists are now re-published from the band cache on the pass where it answers (until the cache settles), so a client that connected early sees the real bands on its next status read rather than the unclipped primary list for the session.

**Reasoning:** #1126's `[floor, ceiling]` clip guaranteed no 409 on a diagonal press but not the same speed on both axes: inside the window the secondary still snapped a continuous-primary chip to its nearest step (0.2 °/s → 0.033, 6× slower N/S than E/W). Intersections publish exactly the rates both axes honour as given, so a chip is never snapped on either axis. The re-publish closes a pre-existing hole where the first-pass capabilities outlived the band cache they were derived from.

**Spec ref:** `Services/TelescopeService.cs` (`PadBandsFrom`, `RepublishPadBandsLocked`), `OpenAstroAra.TestHarness/Alpaca/ScriptedAlpacaDevice.cs` (`RespondWithQuery`); tests in `TelescopeMoveAxisClampTest` (`Pad_bands_are_the_intersections_with_the_secondary_bands_not_its_window`), `TelescopeAxisRatesRepublishTest`.

**Related:** #1230 (follow-ups of #1225), #1126, #1085, #1064, CHANGELOG [Unreleased]


---

### 2026-10-01 — §33 client-pushed update (#1122)

**Decision:** three routes under `/api/v1/server/update`. `POST ""` takes the `.deb` as a raw body (not multipart: one file, no fields, streamable from the client) with an optional `X-Update-Sha256`, returns 202 `ServerUpdateStagedDto { id, package, version, installed_version, size_bytes }`. `POST /{id}/apply` returns 202 `ServerUpdateStatusDto` with `status: "pending"`, emitting `server.restart_imminent { reason: "update", update_id, version, in_seconds }` only after systemd accepted the helper job; one apply at a time. `GET /{id}` returns the same DTO with `pending | applied | rolled_back | failed`, readable from the restarted daemon. Refusals are Problem responses whose `title` is a stable token: `not_packaged`/`helper_unavailable`/`update_in_progress` (409), `too_large` (413), `unknown_id` (404), `not_a_package`/`wrong_package`/`wrong_architecture`/`not_newer`/`checksum_mismatch`/`empty` (422).

The result lives on tmpfs, so after a **reboot** `GET /{id}` is 404: clients treat a 404 after an apply as "outcome unknown" and compare `/api/v1/server/info`'s version with the one they pushed.

**Why:** the restart happens between apply and the outcome, so the outcome has to outlive the process — it lives in the root helper's result file on tmpfs, keyed by the id the client already holds. A `.deb` rather than the §33.3 sketch's tarball keeps dpkg the owner of `/opt/openastroara`.

**Spec ref:** `Endpoints/ServerUpdateEndpoints.cs`, `Services/ServerUpdateService.cs`, `packaging/debian/opt/openastroara/scripts/{update-request,apply-update}.sh`, playbook §33.3.

---

### 2026-10-04 — Rotate camera by hand moves to the Plan screen: exposure, single shot or loop; no sequencer step

**Endpoint(s) or area:** `POST /api/v1/rotation-assist/start` (request gains `exposure_seconds`, `mode`, `binning`), new `POST …/confirm`, `GET …/state` (gains `mode`, `exposure_seconds`, `default_exposure_seconds`, `binning`, `auto_binning`, `max_binning`, `confirmation`; `state` gains `confirming | confirmed | not_confirmed`); the sequencer instruction `OpenAstroAra.Sequencer.SequenceItem.Rotator.RotateCameraByHand` is REMOVED (a saved sequence that still carries it deserialises as an unknown item and is skipped); the run builder no longer emits it.

**Decision:** the by-hand turn is a planning job, not a run step. The readout is driven from the Plan screen's docked **Rotate camera** panel against the framing dial's angle (the planetarium page posts `framing` events — on/off, centre, dialed angle, name — and a `rotateCamera` event from the Framing card's own button, over the loopback channel). `POST …/start {position_angle_deg, exposure_seconds?, mode?}`: `exposure_seconds` 0.01–60 (400 outside; default the profile's plate-solve exposure, reported as `default_exposure_seconds`), `mode` `loop` (default; solve after solve until `stop`) or `single` (one capture + solve, then `state: stopped` with the result kept; a failed solve ends in `error` at once). A start toward the SAME target angle keeps `latest`, `recent` and the frame (the client's keep-going / go-back advice needs the previous sample across single shots); a new target starts the history over.

**Binning and the Done check.** Readout frames run BINNED, Single and Loop alike: `binning` 1–4, never above the camera's maximum (`IAnalysisFrameSource.MaxBinning`, the smaller of Alpaca MaxBinX/MaxBinY; 400 outside), defaulting to that maximum capped at 4 (`auto_binning`; an unknown maximum allows up to 4). A protractor needs no resolution; binned frames download and solve several times faster, and the client suggests the loop exposure as the full plate-solve exposure ÷ bin² (floored at 0.2 s). `POST …/confirm` is the user's Done: the loop stops (its in-flight solve drains), ONE 1×1 frame is taken at the profile's full plate-solve exposure and solved; that solve becomes `latest` (so the picture and the scope box show the real pointing) and `confirmation`, and the readout ends `confirmed` when it sits within the rotation tolerance or `not_confirmed` when it does not — the approval always comes from the full-resolution solve, never the binned one. A solve failure ends in `error`; `start` and `confirm` are 409 while `confirming`, and `confirm` is 409 until a frame has solved toward the current target (none started, a new angle cleared the history, or every frame failed); `stop` cancels a confirmation (→ `stopped`). Everything else — the frame endpoint, the scope box on the sky — is unchanged.

**Reasoning:** parking a run inside a pause to turn the camera put the readout on the Run screen, with Resume as its only exit and no say over the exposure; in the field the turn happens while framing, before any run exists, and a single shot (turn, shoot, compare) is the natural rhythm when loosening a camera. The run keeps `Center and Rotate` for the centring.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1rotation-assist~1start` (…`~1confirm`); `Contracts/RotationAssistDtos.cs` (`RotationAssistModes`), `Services/RotationAssistService.cs` (`ResolveBinning`, `ConfirmAsync`), `Services/RotationFrameSolver.cs` (`IPositionAngleSolver.SolvePositionAngleAsync(exposureSeconds, binning, ct)`, `MaxBinning`), `Services/CameraService.Analysis.cs` (`IAnalysisFrameSource.MaxBinning`); client `widgets/sky_atlas/rotation_assist_panel.dart`, `state/sky_atlas/plan_framing_state.dart`, `assets/stellarium/index.html` (`postFraming`, `openRotateCamera`).

**Related:** the 2026-10-03 entry below (superseded for the sequencer step); tests `RotationAssistServiceTest`, client `rotation_assist_panel_test`, `plan_framing_state_test`.

---

### 2026-10-11 — Guide camera pinned by Alpaca UniqueID; the push re-resolves the device number (#1308)

**Problem:** the §63.17 guide-camera selection is the daemon choice string `Alpaca Camera [host:port/N]`, and AlpacaBridge numbers ZWO cameras in SDK enumeration order, which can change across a restart; after a flip the guider would open the imaging camera.

**Decision:** `Phd2SettingsDto` gains `guider_camera_alpaca_unique_id` ("" = unset / pre-#1308), filled by the client from `GET /equipment/guider/alpacadevicenames`, whose response gains `unique_ids` (`"type/N"` → UniqueID, additive; entries the server reports no id for are left out). Before a full `POST /guider/profile/push` the daemon reads that server's `configureddevices`: a pinned camera at another number or missing is refused (422, message names where it went); a guide camera that resolves to the daemon's main imaging camera, by UniqueID or by same server + number, is refused too. An unreachable management API skips the identity check (logged) and the number is pushed as stored. The §63.4 profile-switch follow is exempt like #1306. Tuning pushes are unaffected.

### 2026-10-11 — The daemon never reads a GPS receiver; the dongle lives on the client (#1305)

**Problem:** the USB-GPS self-sync worker opened every `/dev/ttyUSB*`/`ttyACM*` at 9600-8N1 every 2 min (unsynced) / 50 min (synced), including the port AlpacaBridge held for a serial mount: the mount link fault latched and the tty was left at the wrong speed. The SBC's USB ports are also the scarce resource on a rig.

**Decision:** the worker, the `gps-internal` source and the `internal_gps_available` field of `GET /server/time-sync` are removed. A USB GPS dongle goes on the computer running the client, which reads NMEA itself and relays the fix as `gps-client` (→ state `gps-external`, trust `high`); phones push `gps-mobile`. The client no longer skips a relay because the rig "already has its own dongle". A user who wants the Pi's clock disciplined with no client attached runs gpsd/chrony (§31.4.1); Ara stays out of serial ports it does not own.

### 2026-10-03 — Rotate camera by hand: the rotation readout, the run's target name and frame counter

**Endpoint(s) or area:** `POST /api/v1/rotation-assist/start`, `POST …/stop`, `GET …/state`, `GET …/frame`; the sequencer instruction `OpenAstroAra.Sequencer.SequenceItem.Rotator.RotateCameraByHand` (`PositionAngle`); `GET /api/v1/sequences/{id}/state` and WS `sequence.progress` gain `frames_captured`, and `current_target_name` is now populated; frames' `target_name` for client-built runs.

**Superseded** by the 2026-10-04 entry above: the run builder no longer emits `Rotate camera by hand`, a framing angle now gives a lone `Center and Rotate`, and since #1446 the plain slew centres when "Center target after slew" is on. Kept as the record of the 2026-10-03 decision.

**Decision:** a rig without a rotator cannot act on a framing angle, so the run builder emits `Rotate camera by hand` (after the blind slew, before `Center and Rotate`) when a position angle is set and the rig has no rotator. The instruction starts the daemon's rotation READOUT and parks the run in `paused_awaiting_user` INSIDE the step (it awaits the pause gate itself), so Resume — or an abort — stops the readout before the next instruction takes the camera; with a rotator connected it is a no-op, and on a rig that cannot solve (no solver binary, no optics in the profile) it logs a warning and skips rather than parking the run on a readout that can only fail. The readout: `POST /rotation-assist/start {position_angle_deg}` (202; 400 non-finite; 409 already running / rig cannot solve) loops capture-through-the-analysis-seam → plate solve with the main optics → `RotationAssistStatusDto { active, state: idle|running|stopped|error, target_position_angle_deg, tolerance_deg (the profile's rotation tolerance), seq, started_utc, latest, recent[≤120], within_tolerance, error, consecutive_failures, has_frame, frame_seq }` where a sample is `{seq, solved_utc, solved_position_angle_deg, delta_deg, ra_deg, dec_deg, pixel_scale_arcsec, flipped, frame_width, frame_height}` — `delta_deg` is the signed shortest turn to the target folded into (−90°, +90°] because a frame rotated by 180° is the same framing. `GET …/frame` is the latest solved frame rendered (JPEG, auto-stretched with star rings, `X-Frame-Seq`; 204 before one exists). The loop ends in `error` after 5 consecutive failed solves; `POST …/stop` is 204 once the in-flight solve has drained. No WebSocket events: the client polls like the guide-focus loop. The client turns the delta history into advice relative to the user's last turn (the daemon cannot know which way "clockwise" turns the sky on a given optical train), draws north and the planned framing over the frame (`flipped` reverses the on-screen sense), and pushes each solve to the planetarium as a second "scope" box beside the planned framing.

The run state carries `frames_captured` (int, default 0): the count of frames filed under the run's §40 session, polled with the live status, so the band can show frames landing while a loop's single `TakeExposure` stays one instruction. `current_target_name` is derived from the live tree (nearest DSO target, else the client-built target block — the container carrying an altitude/horizon condition), and `TakeExposure` files its frames under that same name instead of the imaging loop's container name. `sessions.frame_count` increments per insert.

**Reasoning:** the by-hand turn needs a protractor, not a motor: the plate solver measures, the user turns, and the readout is a loop so the picture follows the hand. Sitting inside the pause is what guarantees the camera is free when `Center and Rotate` runs. Frames under the target and a live frame count are the two facts whose absence made a working run look dead on 2026-10-02.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1rotation-assist~1start` (…`~1stop`, `~1state`, `~1frame`); `Contracts/RotationAssistDtos.cs`, `Services/RotationAssistService.cs`, `Services/RotationFrameSolver.cs`, `OpenAstroAra.Sequencer/SequenceItem/Rotator/RotateCameraByHand.cs`, `OpenAstroAra.Sequencer/Utility/ItemUtility.ResolveTargetName`, `Services/SequencerService.LiveStatus.cs`; client `rotation_overlay.dart`, planetarium `scopeBox` command.

**Related:** §38 rotation fidelity, §45 capture-fetch, §59 analysis seam, §64 Live View; tests `RotateCameraByHandTest`, `RotationAssistServiceTest`, `SequencerLiveStatusTest`.

---

### 2026-10-12 — Safety policies: `meridian_refocus`, `meridian_guider_recal`, `unattended_window_*` (#1138)

**Endpoint(s) or area:** profile JSON `safety` (`SafetyPoliciesDto`): `meridian_refocus` ("always" | "if_temp_drifted" | "never", default if_temp_drifted), `meridian_refocus_temp_threshold_c` (default 2.0; the client clamps to 0.5–10), `meridian_guider_recal` ("auto_restore" | "full" | "skip", nullable: null = the pre-field behaviour — guiding restored when a guider is connected, the legacy `meridian_recal_guider` bool alone deciding whether the flight check requires one; the client leaves null in place until the dropdown is used), `unattended_window_start` / `unattended_window_end` (site-local "HH:mm", nullable, default null).

**Decision:** three §58.6 fields land as optional trailing constructor parameters, so an older `profile.json` keeps deserializing. `meridian_recal_guider` (bool) stays on the wire for older clients; the client writes it as `meridian_guider_recal != "skip"`. The executor decides from the store's policy, not the NINA profile's `AutoFocusAfterFlip` (which the store now mirrors for legacy readers). An unknown enum string reads as the default (same posture as `on_disk_space_critical`). The unattended window is two clock strings rather than minutes-from-midnight because that is what a user types and what the spec's example shows; both must parse and differ for the window to apply, otherwise the sun decides as before.

**Reasoning:** the refocus step already existed in `MeridianFlipExecutor` but was unreachable from the server profile; the spec's three-way policy (and its re-centre-before-re-focus order) replaces a flag nothing set. `if_temp_drifted` compares the focuser's temperature with the session's last completed autofocus (`IImageHistory.AutofocusPoints`); with no autofocus this session it re-focuses, with no temperature probe it keeps the focus. The §58.13 morning summary and the §58.12 per-action shutdown list are not in this change (the ladder stays fixed by design, see `UnattendedShutdownService`).

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/components/schemas/SafetyPoliciesDto`; `Services/MeridianFlipPolicy.cs`, `Services/MeridianFlipExecutor.cs`, `Services/UnattendedSeverity.cs`; client `safety_policies_state.dart`, `safety_policies_panel.dart`.

**Related:** #1138, §58.4 steps 3–4, §58.6, §58.10; tests `MeridianFlipExecutorTest` (policy cases), `UnattendedSeverityTest`.

---

### 2026-10-11 — `focus_calibration` carries the measured focuser backlash (#1139, §59.7)

**Endpoint(s) or area:** `GET /api/v1/autofocus/calibration` (`FocusCalibrationDto`), profile JSON `focus_calibration`; WS `autofocus.completed`.

**Decision:** two nullable fields, `backlash_up_steps` and `backlash_verified`, written by the §59.7 layer-1 probe the Classic sweep appends (three analysis frames at best focus: control below, straight return, compensated return). Only the UPWARD direction is measured and stored: the sweep and Smart Focus approach every position from above, so upward backlash is the only one that ever bites (the Smart bracket's + side). `autofocus.completed` carries the same pair when the probe measured; the probe's frames appear on the run record with phase `backlash`. A calibration written before the fields existed, or a probe that could not measure, reads null.

**Reasoning:** the playbook's layer 1 steps up through OUT corrections until HFR snaps back; inverting the sweep's own fitted V turns the one return shot into the distance directly, so the probe costs two or three frames instead of eight to ten. Backlash lives on `focus_calibration` rather than in the autofocus settings because it is derived data tied to the calibration's rig, invalidated by the same recalibrate. Layers 2 (passive refinement) and 3 (device-signature invalidation) are not in this change.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/components/schemas/FocusCalibrationDto`; `Services/AutofocusSweepService.Backlash.cs` (the probe that writes the pair).

**Related:** #1139, §59.7, §59.2; tests `AutofocusBacklashProbeTest`, `SmartFocusRunnerTest`.

**Addendum 2026-10-17 (#1385):** the fields are still measured and stored, but nothing compensates by them any more. The Smart bracket's + side, the one upward move, is now entered from above through an overshoot of one bracket (`AutofocusSweepService.Smart.cs`, `BracketMoves`), so no move depends on a measured backlash. The probe measures at the V's flat bottom, where it cannot see a shortfall: on 2026-10-17 it verified 0 on a ZWO EAF whose upward move then landed ≈ 40 steps short and the bracket read "no clear rise". `backlash_up_steps` / `backlash_verified` are informational (run record, client readout) until a later layer uses them.

**Addendum 2026-12-15:** a sweep with trigger `sequence` skips the probe while a verified value above 0 is stored; `autofocus.completed` then has no `backlash_up_steps` / `backlash_verified` and the run record has no `backlash` probes. `manual` and `offset calibration` runs still measure. A verified value above 0 is only replaced by another one: an unverified, empty or 0 result no longer overwrites it. `POST /autofocus/recalibrate` and a changed focuser or camera still clear it. The stored value sizes the overshoot of every landing from above. On the rig two sweeps inside one imaging run took three extra shots (27 s) each for the 55 steps already verified, and the first replaced it with an unverified 58.

---

### 2026-10-13 — Imaging → Unguided profile section (`/api/v1/profile/unguided`) (#1264)

**Endpoint(s) or area:** `GET`/`PUT /api/v1/profile/unguided` (`UnguidedSettingsDto`), profile JSON `unguided`.

**Decision:** the knobs behind the Tracking Probe, the Unguided Exposure Guard and Center After Drift become a profile section, shaped like `autofocus` / `polar_align`: `{guard_enabled, eccentricity_tolerance, good_eccentricity, step_down_after, step_up_after, probe_rungs_seconds[], recentre_drift_arcmin, recentre_solve_every_n, prior_tolerance_basis}` with constructor defaults equal to the shipped behaviour (true, 0.5, 0.3, 2, 10, [10,30,60,120], 10, 1, `max`), so a pre-#1264 profile back-fills unchanged. The PUT validates at the write boundary (400 problem details): tolerance in (0, 1], the round bar strictly below the trailed bar, counts ≥ 1, the ladder 1–10 strictly ascending positive exposures, drift > 0, basis ∈ {`max`, `pixel`, `seeing`}. The client builds the sequence nodes from this section (the guard is omitted when `guard_enabled` is false; the probe and the re-centre stay); the daemon reads only `prior_tolerance_basis`, when it turns the mount's spec sheet into a prior (`MountSpecSheet.Tolerance`: `max` = one pixel or half the seeing disc, whichever is larger; `pixel`; `seeing`). The probe's FWHM rule (1.2× the first usable rung) and the 2 × prior cap stay fixed.

**Reasoning:** the run is cooked from the rig on the client, so the knobs that shape nodes live where the nodes are built and ride on the body like every other node field; the one knob the daemon itself consumes (the prior's tolerance basis) lives in the same section so the user has one panel. The section is on the profile, not a client preference, because the guard thresholds are a property of the rig and must follow it between clients.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1profile~1unguided`; `Contracts/ProfileDtos.cs` (`UnguidedSettingsDto`), `Endpoints/ProfileEndpoints.cs` (`PutUnguidedSettings`), `Services/MountSpecSheet.cs`; client `unguided_settings_state.dart`, `imaging_run_body.dart` (`UnguidedOptions`), `imaging_unguided_panel.dart`.

**Related:** #1264 (issue's "Settings (registry + help entries per §61.4/§69.4)" box), PR #1318 (the nodes), PR #1334 (the spec-sheet prior); tests `UnguidedSettingsTest`, client `unguided_settings_state_test`, `imaging_run_body_test`.

---

### 2026-10-11 — Unguided exposure ceiling: `tracking_calibration`, `/api/v1/tracking/*`, `tracking_probe.*` (#1264)

**Endpoint(s) or area:** `GET /api/v1/tracking/calibration` (`TrackingCalibrationDto`, 404 = never measured), `POST /api/v1/tracking/recalibrate` (204, clears), profile JSON `tracking_calibration`; WS `tracking_probe.started` / `tracking_probe.rung_complete` / `tracking_probe.completed`; sequence `$type`s `OpenAstroAra.Sequencer.SequenceItem.Telescope.TrackingProbe` and `OpenAstroAra.Sequencer.Trigger.Telescope.UnguidedExposureGuard`.

**Decision:** the unguided tracking ceiling is daemon-owned derived data on the profile, shaped like `focus_calibration`: `{ceiling_seconds, measured_utc, polar_align_error_arcmin?, pixel_scale_arcsec?, seeing_fwhm_arcsec?, prior_seconds?, source: "measured"|"prior", rungs: [{exposure_seconds, eccentricity?, fwhm_px?, stars, usable, passed}]}`. The sequencer's `TrackingProbe` writes it; the client only reads it (readiness fact, advisor line) and may clear it. The probe's live stream mirrors the autofocus lifecycle: `started {target, rungs, prior_seconds?}`, `rung_complete {rung_index, exposure_seconds, eccentricity?, fwhm_px?, stars, usable, passed}`, `completed {ceiling_seconds?, prior_seconds?, source, usable_rungs, summary}`. The instruction carries `Rungs`, `MaxExposure`, `PriorSeconds` and, after it ran, `CeilingSeconds`; the trigger carries `Rungs`, `MaxExposure`, `EccentricityTolerance`, `GoodEccentricity`, `StepDownAfter`, `StepUpAfter`. Light frames' `eccentricity` column is now written by the §59.5 post-capture analysis (median star eccentricity, e = √(1 − roundness²)).

**Reasoning:** the run is cooked from the rig on the client, so the probe and guard are ordinary sequence nodes the client emits when `RigCapabilities.guider == false` rather than server-side injection — a saved or imported body stays self-describing, and a guided rig's body is byte-for-byte unchanged. Storing the measurement on the profile (not in the run) makes the next night's prior the measured one. The ceiling is applied by rewriting the imaging loops' `TakeExposure.ExposureTime` and `LoopCondition.Iterations` in the live tree, which the #1068 ETA estimator and the live status already read, so no new progress wire shape was needed. `usable`/`passed` ride on every rung so the client can draw the ladder like the autofocus probes. A separate `tracking` route group (not `autofocus`) keeps the two calibrations independently clearable.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1tracking~1calibration` (…`~1recalibrate`); `Contracts/TrackingCalibrationDtos.cs`, `Services/TrackingProbeService.cs`, `Services/FrameQualityFeed.cs`, `OpenAstroAra.Sequencer/SequenceItem/Telescope/TrackingProbe.cs`, `OpenAstroAra.Sequencer/Trigger/Telescope/UnguidedExposureGuard.cs`, `OpenAstroAra.Sequencer/Utility/UnguidedExposureWriter.cs`; client `imaging_run_body.dart`.

**Related:** #1264 (prior from the bridge's mount spec sheet is AlpacaBridge #815), §59.5 frame analysis, #1068 ETA, §45.13 polar-alignment log (the record's `polar_align_error_arcmin`); tests `UnguidedExposureCeilingTest`, `TrackingProbeServiceTest`.

**Client consumption (2026-10-12, #1264 client half):** `TrackingApi` reads `GET /tracking/calibration` (404 → none) and posts `/recalibrate`; the readiness card shows the ceiling as an informational mount fact, the sub advisor prints "Unguided: about N s" beside the sky-limited figure on a rig with no guider, the Sequence tab folds `tracking_probe.*` into a live ladder readout and the ticker, and Settings → Imaging → Unguided shows the record with Recalibrate. The client does NOT send the stored ceiling as the probe's `PriorSeconds` — the daemon starts from `tracking_calibration` on its own, and `PriorSeconds` is reserved for a real spec-sheet value so a Recalibrate is never overridden by a frozen body figure. No wire change.

**Stage 1 — spec-sheet prior (2026-10-13, #1264):** `TelescopeCapabilitiesDto.mount_specs` (`MountSpecSheetDto`: `driver_id`, `model`, `source` = manufacturer|measured|community, `worm_period_s?`, `periodic_error_pp_arcsec?`, `has_encoders`, `has_pec`, `mount_type?`, `max_payload_kg?`, `notes?`) carries the mount's spec sheet read once per connect from the bridge's custom Alpaca action `openastro:specs` (AlpacaBridge #815 shape, schema `openastro.mount-specs/1`); null when the driver lists no such action or the JSON does not parse. The tracking probe's prior resolution is now body → stored `tracking_calibration` → spec sheet turned into seconds for THIS rig (`MountSpecSheet.UnguidedPriorSeconds`: tolerance = max(1 px × pixel scale, 0.5 × site typical seeing), pe_rate = 2π·(pp/2)/worm (0 with encoders), pa_rate = 15.04·sin(latest polar-align error), t = tolerance/rate floored at 5 s), each with a named source for the divergence notification (`ITrackingProbeExecutor.ResolvePriorWithSourceAsync`). `GET /api/v1/tracking/prior` → `TrackingPriorDto {seconds?, source?}` serves that resolution (with no body value) so the client never recomputes it: the sub advisor prints "Unguided: about N s (from the mount's spec sheet (manufacturer); the first run measures it)" from this route, and shows the sheet itself as a mount readiness fact and on Imaging → Unguided. `source` on the sheet is null when the bridge did not say. The bridge-side afternoon lookup (`GET /openastro/v1/specs/telescope/{driverId}`) is not consumed yet. Wire: the new nullable capabilities field and the new `GET /api/v1/tracking/prior` route (openapi.yaml regenerated).

---

### 2026-10-12 — Center After Drift trigger re-ported; `InputCoordinates` declination sign (#1195)

**Endpoint(s) or area:** sequence `$type` `OpenAstroAra.Sequencer.Trigger.Platesolving.CenterAfterDriftTrigger` (NINA's `NINA.Sequencer.Trigger.Platesolving.CenterAfterDriftTrigger` maps to it on import); the `InputCoordinates` JSON shape every sequence body carries (`SlewScopeToRaDec`, `CenterAndRotate`, altitude conditions, this trigger).

**Decision:** the trigger carries NINA's fields unchanged — `Coordinates` (`InputCoordinates`), `DistanceArcMinutes` (default 10), `AfterExposures` (default 1) — and no runner: it re-centres through the daemon's §28 centering seam. Drift is measured from the saved lights themselves (the daemon plate-solves every Nth catalogued LIGHT from disk, seeded with the mount position), never from an extra capture; a frame that does not solve leaves the trigger quiet. The client's run builder attaches it to each imaging loop on a rig without a guider, aimed at the target. `InputCoordinates` follows NINA's shape for a negative declination: `DecDegrees` is SIGNED (`-5` for −5°24′) and `NegativeDec: true` marks the sign, which alone carries the −0°xx′ case. The client wrote an unsigned `DecDegrees` with the flag before this change; the daemon decoded that as `DecDegrees − M/60 − S/3600` (−5°24′ → −4.6°). The client now writes signed degrees and reads both shapes.

**Reasoning:** re-centre decisions belong in the sequence (NINA plans carry the trigger, and it is the unguided rig's only pull back onto the framing), while the solve belongs to the daemon, which owns the files and the solver. Reusing the light avoids a capture per cadence on a Pi that is already analysing every frame. The declination fix changes no daemon code: the daemon was NINA-faithful, the client was not.

**Spec ref:** `OpenAstroAra.Sequencer/Trigger/Platesolving/CenterAfterDriftTrigger.cs`, `OpenAstroAra.Sequencer/Interfaces/IFrameSolveFeed.cs`, `Services/FrameSolveFeed.cs`; client `trigger_catalog.dart`, `imaging_run_body.dart`, `util/input_coordinates.dart`, `sequence_field_editor.dart`.

**Related:** #1195, #1264 (periodic re-centre leftover), #1272 (custom coordinates — southern targets were affected); tests `CenterAfterDriftTriggerTest`, `input_coordinates_test.dart`.

---

### 2026-10-12 — API hardening: stale-session 409, WebSocket connection cap, frame files confined to the capture roots (#1194)

**Endpoint(s) or area:** every mutating `/api/v1/*` route (`X-Ara-Session` header), `GET /api/v1/ws` (503), `GET /frames/{id}/download|preview|thumbnail|histogram`, `POST /frames/bulk-delete|bulk-export`, the plate-solve frame loader.

**Decision:** (1) The §27 single-client policy is **advisory on REST for a request without `X-Ara-Session`**: a pre-§27 client, a script or a WILMA whose connect was refused keeps full REST access, as `ClientSessionService` has always documented. What is enforced is the stale holder: a non-GET/HEAD/OPTIONS request under `/api/v1` that presents a session id other than the current holder's is refused with **409 `https://openastro.net/errors/stale-session`**; `POST /server/connect` and `/server/disconnect` are exempt. With no holder at all nothing is stale. The client sends the header on its WebSocket upgrade today and not yet on REST; when it does, a taken-over client's commands are refused instead of racing the new holder. (2) The WebSocket endpoint admits at most **16** concurrent sockets (`WsConnectionGate`); the 17th gets **503 `ws-too-many-connections`** with `Retry-After: 30` before the upgrade, and Kestrel's `MaxConcurrentUpgradedConnections` (32) is the hard belt. (3) On the frame endpoints (download, preview, thumbnail, histogram, bulk export, bulk delete, the plate-solve loader) a catalogued `file_path` is served, exported or deleted only when it sits under a **capture root**: the profile's save directory (read live), the §29 store mount `/media/openastroara`, or the profile-dir `frames/` fallback the camera writes to when the save directory is unavailable. Paths are normalised first, and a file that is itself a symlink resolving outside the roots is refused (a linked night *directory* inside a root is followed: users legitimately link night folders to other disks). `POST /server/emergency-stop` is exempt from the stale-session check like connect/disconnect. A refused row reads exactly like a missing file (placeholder preview, `null` download, skipped in an export, deleted from the catalog but left on disk by a bulk delete) and logs one warning naming the path; a bulk delete of a FITS the user already removed by hand still sweeps its sidecars when the path is under a root. The daemon's own internal reads of frames it just wrote (the Center After Drift solve) are not routed through the check.

**Reasoning:** enforcing the session on header-less requests would break every pre-§27 client and the daemon's own scripts for no gain against the realistic failure, which is a client that WAS the holder and keeps driving after a takeover. The cap exists because each socket costs a per-subscriber channel and a send loop on a Pi and nothing bounded a reconnect storm. Frame paths come from the daemon's own writes, so confining reads to where the daemon writes costs nothing in the normal case and stops a corrupt or edited row from turning `/download` into a file server. The roots are read live so a changed save directory is honoured; frames captured under an earlier, hand-set save directory outside the store are the one case that stops being servable until that directory is configured again.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1ws` (503); `Endpoints/SessionGuard.cs`, `Endpoints/WebSocketEndpoints.Gate.cs`, `Services/ClientSessionService.cs` (`IsStaleSession`), `Services/SqliteFrameRepository.cs` (`ConfinedExistingPath`).

**Related:** #1194, §27, §28, §29, §60.9; tests `ApiHardeningTest`, `FrameFileConfinementTest`.

---

### 2026-10-12 — Store detection: one probe for `is_ara_store`, the storage numbers and the capture gate (#1231)

**Endpoint(s) or area:** `GET /api/v1/storage/devices` (`StorageDeviceDto.is_ara_store`), `GET /api/v1/storage/space` free/total bytes and the §29 disk-space monitor, the per-frame pre-capture store gate, the `storage.devices_changed` watcher.

**Decision:** `is_ara_store` is true only when lsblk shows the device at `/media/openastroara` AND the daemon's own mount probe says a filesystem of its own is mounted there; after a restart with no disk the root partition (systemd's self-bind of the empty directory) is no longer offered as the store. The storage free/total numbers and the disk-space monitor return "not resolvable" (null, no false alarm) for a save directory under an ejected store instead of the root disk's figures. The probe itself now reads `/proc/self/mountinfo` first: the store entry's `major:minor` must differ from the nearest ancestor mount's, or, when it is the same device, its `root` must not be the store path inside that ancestor (the systemd self-bind) — so an intentional `mount --bind /srv/frames /media/openastroara` and a btrfs subvolume are stores. A device number with no `/sys/dev/block/<maj:min>` entry (disk unplugged under a namespace-private bind) reads as ejected. `/proc/self/mounts` (the #1207 source-name rule) is the fallback when mountinfo is unreadable; neither readable is "unknown", which every consumer treats as "do not refuse" (capture proceeds, watcher skips the tick, lsblk's column stands).

**Reasoning:** three consumers had three different answers to one question; the probe was already the capture gate's and is the only one that reads the daemon's own namespace. mountinfo carries the two fields that make the decision exact (device number, bind root) where the mounts table only has a device name, which cannot separate a self-bind from a deliberate bind. The detached-disk case was the untested mid-session eject from the #1226 review; the sysfs check answers it without a VM reproduction (not run), by asking the kernel whether the block device still exists.

**Spec ref:** `Services/StoreMountProbe.cs` (`IsStoreMountedFromMountInfo`, `DeviceExists`), `Services/StorageDeviceService.cs` (`ParseDevices`), `Services/DiskSpaceMonitor.cs` (`StoreEjectedFor`), `Services/CameraService.cs` (`StoreEjected`), `Services/StorageDeviceWatcher.cs` (`BuildSnapshot`).

**Related:** #1231, #1226, #1207, §29; tests `StoreDetectionFollowUpsTest`, `StorageStoreMountProbeTest`.

---

### 2026-10-12 — Mosaic projects persist; panel progress is derived from the frame catalog (#1146, §47)

**Endpoint(s) or area:** `/api/v1/mosaics` (list/get/create/delete, `/{id}/panels`, `/{id}/progress`); `MosaicCreateRequestDto` gains `panels` (`[{ra_degrees, dec_degrees}]`, row-major, `panel_count_x × panel_count_y` of them) and `frames_per_panel`; `MosaicPanelDto` gains `frames_captured`; the placeholder's seeded "Veil nebula 3×2" fixture is gone.

**Decision:** `SqliteMosaicService` replaces `PlaceholderMosaicService`. Tables `mosaics` and `mosaic_panels` hold the plan and the per-panel J2000 centres; **completion is never stored**. A panel's light frames are the catalog rows whose `target_name` is the panel's target block, `"<name> i/N"` (1-based, row-major) — the name the client's run builder already gives each panel block — so `status` (`pending` / `in_progress` / `done` at ≥ `frames_per_panel` lights), `frames_captured`, `target_frame_id` (newest light) and the progress record (`completed_panels`, `current_panel_index` = lowest started-not-done panel, `frames_captured_total`) are computed at read time from `frames`. Centres come from the client when it sends the right number (the planetarium's drawn grid, now carried on the add-to-sequence event with `cols`/`rows`/`overlapPercent`); otherwise the daemon spreads a grid from the profile optics (FOV × (1 − overlap), rotated by the PA, tangent-plane deprojected), or puts every panel at the centre when no optics are configured. `crosses_ra_wrap` (§47.3) is set from the field width and declination; unknown width → false. The client registers a project best-effort after a connected mosaic run is created or appended (`frames_per_panel` = what one panel's block will capture: the run's frame count, or the sum of a filter plan's step counts; `center_ra_degrees` = the circular mean of the panel centres); a failed registration never fails the run. `panel_count_x`/`panel_count_y` are clamped to 32. The Library shows a Mosaics section (name, grid, panels done, lights, a dot per panel).

**Reasoning:** the run already encodes the mosaic as N named target blocks, and the catalog already files every light under its block's name; deriving progress from that keeps one source of truth and makes restarts, repeat nights and Library deletes correct for free. Storing completion would have meant a second bookkeeping path the sequencer has to update.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1mosaics`; `Services/SqliteMosaicService.cs` (`PanelTargetName`, `TryPanelIndex`, `GridCentres`, `CrossesRaWrap`), `Services/SqliteAraDatabase.cs` (`mosaics`, `mosaic_panels`); client `models/library/mosaic.dart`, `services/mosaic_api.dart`, `state/library/mosaics_state.dart`, `widgets/library/mosaics_section.dart`, `state/sequencer/create_imaging_run.dart` (`_registerMosaicProject`), `assets/stellarium/index.html` (`cols`/`rows`/`overlapPercent` on `addToSequence`).

**Related:** #1146, §47, §47.3, §38 (panel target blocks); tests `SqliteMosaicServiceTest`, `mosaic_test.dart`, `mosaics_section_test.dart`, `create_imaging_run_mosaic_project_test.dart`.

---

### 2026-10-03 — Smart Focus judges "in focus" against the HFR the sweep measured

**Where:** `GET /api/v1/autofocus/calibration` (`FocusCalibrationDto`), profile JSON `focus_calibration`.

**Change:** `in_focus_hfr` (nullable) — the HFR the calibrating sweep measured on its confirmation
frame at best focus (the fit's predicted minimum when no confirmation frame was usable). The inverse
map's in-focus HFR and its fold-table anchor use it when present; Smart Focus's "already in focus"
target is that value × 1.10 (was the re-fitted minimum × 1.05). A calibration written before the field
existed carries null and behaves as before. A Smart run whose confirmation frame reads lower than the
stored value lowers it (the sweep's own confirmation can sit a few steps off the true minimum).

**Same day, the drawn V:** a bracket-confirmed Smart run now fits the V through its own three to five
shots with the sweep's fitter (`fit.algorithm` parabolic/hyperbolic, real `r_squared`), so the curve
passes through the dots; the calibration model curve (`algorithm: "calibration"`) only stands in when
those points will not fit. The classic sweep fits its V on the probes that saw at least 10 % of the
best-populated probe's stars (`TrimThinWings`): far-wing probes on doughnut images stop tracking defocus
and dragged the fitted minimum up and sideways. Dropped probes stay in `probes` (they were measured).

**Why:** the map re-fitted its minimum from the stored samples. A lumpy 15-point sweep re-fitted to
1.62 px while the same sweep's confirmation frame measured 0.96, so every Smart shot under 1.70 px
"was in focus" (2026-10-03) and the drawn calibration curve bottomed well above the measured points.

### 2026-10-18 — A manual slew during a sequence run is refused until the caller says so

**Endpoint(s) or area:** `POST /api/v1/equipment/telescope/slew` (`SlewRequestDto` gains `force?: bool`, default false; new 409 refusal); `ISequencerService.ActiveRunIdsAsync`.

**Decision:** while a sequence run is in progress (starting, running, paused, or parked awaiting the user; not terminal, not already aborting) a slew that is neither a sync nor forced is refused with 409, problem title `run_in_progress`, and a detail sentence naming the consequence and the way out ("… slewing now stops guiding and pauses the run awaiting you. Repeat with force to slew anyway."). A repeat with `force: true` is accepted as before (202). A sync never moves the mount and is never refused. Clients ask the user on that title and repeat forced on yes (the mount panel's dialog; the Planning page asks before it unparks, since its unpark is not gated). The refused request never reaches the telescope service.

**Reasoning:** rig night 2026-10-18: a Planning GoTo was accepted mid-dither, the guider stopped (stop-guiding-when-slewing) and the run parked awaiting the user, with nothing to say a run was active. Pausing is the safe outcome; the user should be told first.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1telescope~1slew`; `Endpoints/EquipmentEndpoints.cs` (`SlewAsync`), `Services/MoveAdmission.cs` (`MountHeldRefusal`, #2139/#2140), `Services/RigOccupancy.cs` (`Holders(RigHolding.Mount)`, `RegisterSession`; #2140); tests `EquipmentEndpointsSlewTest`, `SequencerServiceTest`, client `equipment_mount_panel_test`.

**Related:** CHANGELOG [Unreleased]; #1364 rig checklist.

### 2026-10-03 — Smart Focus: a reads-as-focused shot is bracketed before it counts

**Where:** the `autofocus.*` WebSocket events (`fallback_classic` reasons) and the run record's `probes`.

**Change:** when Smart Focus's first shot reads at or under the calibrated in-focus HFR it no longer
completes on that one shot. It takes one shot either side at the calibration's half-width (where the
HFR should have doubled; half the classic span when no half-width is stored), returns to the centre,
and accepts the centre as the minimum only when both sides read ≥ 1.3× the centre (the run then goes
on to the vertex and confirmation shots under "Five shots" below). A side under 0.97× the centre, no
clear rise, or a bracket shot with too few stars falls back to the classic sweep with the new
`fallback_classic` reason `bracket_failed`. The run record carries the bracket's three `smart` probes.

The bracket runs backlash-consistently: the − side first (moving down, the direction every calibration
sample was approached from), then the + side, then the centre re-entered from above through the run's
overshoot (addendum 2026-12-25 below), so the focuser rests on the same side of its backlash as the calibration's best. A
confirmation frame is then taken at the centre (`final_hfr` / `final_stars` / the picture are measured
there, as for the sweep). The run record's `fit` is the V fitted through the run's own shots (see
"Same day, the drawn V" above). Only when those points will not fit does it carry the calibration's
model curve instead — `algorithm: "calibration"`, `r_squared: 1`, `best_position` = where the run ended,
`curve` = h₀·√(1 + 3(d/w)²) over ±1.3 half-widths. The client shows no R² for that algorithm.

**Five shots (same day):** after the bracket, the parabola through the three shots gives a vertex. When
it sits off the centre (and inside the bracket; outside is "no V" → `bracket_failed`) shot 4 is taken
there, landed from above, and the position is kept only when that frame reads < 0.97× the centre shot;
otherwise the focuser returns to the centre from above. Shot 5 is the confirmation frame at the final
position. `total_steps` for a Smart run is now 5 (`SmartMaxShots`); the predict path still completes
in 2–3. The run record's `smart` probes carry up to four points and `fit.best_position` is the final
position.

**Why:** one shot against a stored number is a claim, not a check — a calibration from a lumpy sweep,
or a lucky frame, says "in focus" just as readily (2026-10-03: four one-shot runs at 0.957–0.985 while
the sweep's own curve was far from a clean V).

**Addendum 2026-12-15:** a lopsided bracket is accepted. One side must still read ≥ 1.3× the centre, the
other only ≥ 1.1×. When the weaker side is under 1.3×, the centre is off focus, so the run rests at the
vertex when shot 4 there reads at most 1.03× the centre; a worse or untrustworthy shot 4 falls back with
`bracket_failed`. With both sides ≥ 1.3× nothing changes. On the rig a focuser 24-28 steps off after
normal temperature drift read 1.21× and 2.4× on a ±79 bracket: refused twice, 25 shots each time, for a
position within 6 steps of the vertex. No new field, event or reason.

**Addendum 2026-12-22:** a Smart shot near focus with under 30 stars is taken again at twice the exposure
(up to 10 s) before it counts as too few, and the run keeps the exposure that found more. `too_few_stars`
and a `bracket_failed` for thin sides now mean the longer frame did not help. When a bracket side needed a
longer exposure, the centre (and the other side) are taken again at it, so the record can carry two `smart`
probes at one position: the one not used has `kept: false`. Each shot taken again adds one to `total_steps`
(5 → at most 7), so `completed_steps` counts every shot and never goes over it. Clients show those two
numbers and do not count `probes`.

**Addendum 2026-12-25:** a Smart shot is also judged on its 8× software-binned frame. When that reads more than
twice what the rig reads in focus, the shot does not count, whatever its full-resolution HFR and star count say:
`fallback_classic` with the existing reason `outside_calibrated_range`, or `bracket_failed` for a bracket shot (which
still counts when it also reads 1.5 times its centre at full resolution, and the centre has a binned reading). No
longer frame is taken of such a field. In a very dense field (more than one full-resolution star per 4000 pixels) the
stars run together in the bins, so the binned reading refuses neither a shot nor a sweep there. The stored
calibration (`FocusCalibrationDto`) gains the optional `in_focus_binned_hfr`, the lowest binned HFR of the sweep that recorded it, or null when binning lost the stars of a
probe next to focus. Without it the limit is estimated from `in_focus_hfr`, and it counts for at most 1.3 times that
estimate. A classic sweep whose binned readings stay above that limit with no minimum of their own, or that
still fall at one end, is not a success: the search goes on from there, within the same limit of two more sweeps.
Readings just over the limit that fall towards probes whose stars binning lost, most of the sweep, do not count.
Every landing from above, in a Smart run too, overshoots by at least the half-width of the sweep until a verified
backlash is stored; then by one sweep step or 1.5 times the backlash, whichever is more (§59.7). The coarse search and
the return to the start after a failed or cancelled run land from above too.
The `reason` of `autofocus.failed` and of the run record is now plain words for the user to act on; the fit numbers
(`usable`, `inRange`, `R²`) it used to carry are in the daemon log. No new event or reason code.

### 2026-10-03 — Guide-camera live focus: the expected in-focus HFR

**Where:** `GET /api/v1/equipment/guider/focus` (`GuideFocusStatusDto`).

**Change:** two optional fields, `expected_hfr` and `plate_scale_arcsec` (both nullable, absent-as-null
for an older daemon). `expected_hfr` is the HFR in pixels an in-focus star should read on the guide
camera, from the profile's guide optics: a guide scope uses the §63.19 guide focal length and guide pixel
size; an off-axis guider uses the main telescope's focal length and aperture with the guide pixel size.
Seeing (3" assumed) and the aperture's Airy FWHM add in quadrature, HFR ≈ FWHM/2 at the plate scale,
floored at 0.7 px (what the §59 detector reads for a sub-pixel star). Null when the profile has no guide
focal length or pixel size.

**Why:** the live-focus advice compared one frame with the frame four earlier at 3 %. On a guide scope
at 6.4"/px the HFR sits at the detector floor (0.76 px) and jitters ±0.05 px, so a focuser nobody was
touching was told "Keep going" and "Go back" in turn (2026-10-03). The client now says *In focus* at or
under `expected_hfr` × 1.3 before it reads any trend, and the trend compares 3-frame medians. The sample
HFR itself is now the median over the 12 brightest stars rather than the mean over every blob, so faint
stars flickering across the threshold no longer move the number.

**Self-stop (same day):** `stop_reason` (nullable string) on the same DTO. The daemon ends the loop
itself with `"in_focus"` once the median HFR over the last 10 measurable frames (≥ 2 stars) is at or
under `expected_hfr` × 1.3 — a median rather than a streak, since seeing throws single frames well above
the line (an OAG at 3000 mm would never hold ten clean frames in a row). A user stop leaves it null. A
start now resets the frame counter (`seq`), the trend (`recent`), the picture and the stop reason, so a
refocus run never carries frames from before it; the client clears its chart from the same payload.

### 2026-11-03 — Live stacking (server side): `POST/GET /equipment/camera/liveview/stack…`

**Endpoint(s) or area:** `POST /api/v1/equipment/camera/liveview/stack/start`, `POST …/stack/reset`, `POST …/stack/stop`, `GET …/stack`, `GET …/stack/frame`.

**Decision:** stacking is opt-in per Live View session and rides the running loop. `stack/start` (202, no body) enables it for the session that runs now; 409 when Live View is not active, when the session is a one-shot-colour camera at 1×1 binning (a later slice stacks colour), or when the session's frame size is known and over 12 MP. `stack/reset` empties the stack and keeps it enabled, `stack/stop` disables and empties it; both are 204 and idempotent. The stack also clears and turns off when Live View stops, self-stops, disconnects or restarts, so a new session never stacks until `stack/start` is called again. `GET …/stack` returns `LiveStackStatusDto { enabled, session_id, stack_seq, frames_stacked, frames_unregistered, rejected_samples, reference_stars, width, height, last_offset_x, last_offset_y, last_rotation_deg, last_outcome: reference|stacked|unregistered|wrong_size|too_large|dropped, last_frame_at_utc }`; `enabled` is true only for the running session, and `stack_seq` counts frames added and never goes back. `GET …/stack/frame` is the stretched stack as `image/jpeg` (≤ 1024 px, `Cache-Control: no-store`, headers `X-Stack-Seq`, `X-Live-Session`, `X-Stack-Frames`), 204 until a frame is stacked. The existing `/liveview` and `/liveview/frame` are unchanged (the live JPEG stays the raw frame). A camera service without live stacking answers 501 `not-implemented`.

Each frame is aligned to the first one with the stars the §59 detector finds (shift and rotation, no scale) and folded into a per-pixel running mean with 3-sigma clipping, so satellite trails and cosmic rays drop out. Frames that cannot be matched are counted in `frames_unregistered` and never stacked; after 10 in a row the stack restarts on the new field. The work runs on the Live View loop thread after the live JPEG is published and outside the capture gate: with stacking on, the live frame rate drops (detection, resample and a second JPEG per frame; annotated Live View runs the detector twice), and a manual capture is not delayed by it.

**Reasoning:** an always-on stack would cost a 12 MP float pass per frame for users who only focus. Hanging the engine on the camera service through its own interface keeps the shared service interface and the DI wiring untouched. A client polls `stack` and `stack/frame` the way it polls Live View.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1camera~1liveview~1stack`; `Endpoints/LiveStackEndpoints.cs`, `Services/LiveStack/LiveStackEngine.cs`, `Services/CameraService.LiveStack.cs`, `Contracts/LiveStackDtos.cs`.

**Related:** §64 Live View, §64.17 live stacking; tests `LiveStackEngineTest`, `LiveStackEngineLimitsTest`, `LiveStackEndpointsTest`, `CameraServiceLiveStackLifecycleTest`.

### 2026-10-03 — Setup → Smart Focus: the autofocus run record and the guide-camera focus loop

**Endpoint(s) or area:** `GET /api/v1/autofocus/state`, `GET /api/v1/autofocus/frame`, `POST /api/v1/autofocus/cancel`; `POST /api/v1/equipment/guider/focus/start`, `POST …/focus/stop`, `GET …/focus`, `GET …/focus/frame`; `POST /api/v1/equipment/camera/connect` gains a 409; WebSocket `autofocus.step_complete`, `autofocus.curve_fit`, `autofocus.completed`, `autofocus.failed`.

**Decision:** the daemon keeps ONE in-memory record of the current / most recent autofocus run (`AutofocusRunDto`: state `idle|running|complete|failed|cancelled`, mode, phase, trigger `manual|sequence`, every probe `{index, phase: coarse|fine|smart, position, hfr, stars, kept}`, the fit `{algorithm, r_squared, best_position, predicted_hfr, within_sampled_range, curve: [{position, hfr}]}` sampled by the daemon from the model it actually fitted, the final position / measured HFR / star count, `reason` + `restored_position` on failure, and `has_frame`/`frame_seq` for the rendered picture). `GET /autofocus/frame` serves that picture (JPEG, auto-stretched with star rings, ≤1024 px, `X-Frame-Seq`, 204 before one exists): the latest kept probe while the sweep runs, a confirmation frame taken AT best focus once it completes — so `final_hfr` is measured, not predicted (the prediction stands in when the confirmation frame is unmeasurable). `POST /autofocus/cancel` (202 / 409 `not_running`, now the `reason` `autofocus-not-running`: see the 2026-12-26 #1847 entry) cancels the run whoever started it; the sweep restores per `restore_position_on_failure` and the record ends `cancelled` (a cancel during the `confirming` phase, whether the user's or a sequence abort, is accepted but ignored: the focuser is already at best focus, so the run ends `complete`); the focuser endpoint's job also lands `cancelled` (it reads the record) rather than failed. The Classic sweep now publishes `autofocus.step_complete` per probe (coarse and fine, `kept` false for a dropped probe), `autofocus.curve_fit` per sweep attempt, and every run closes with `autofocus.completed` or `autofocus.failed` (`reason: "cancelled"` for the user's cancel) — the §59.15 shapes with `phase`/`kept`/`total_steps` added. Clients hydrate from `/autofocus/state` on open and after a WS reconnect and treat the events as change notifications.

**Addendum 2026-12-15:** `GET /autofocus/frame` shows the latest probe, not only the latest kept one. A fine or coarse probe too blurred to measure now has its picture, with `frame_hfr` null (it was 0 for an unmeasurable frame). A measurable coarse probe is pictured only when `trigger` is `manual`, also with a null `frame_hfr`, so a plan's refocus renders no more than it must (about 1.2 s a picture on that rig). Backlash shots still have none, and the last picture is still the confirmation frame. On the rig a sweep far from focus gave no new picture for 90 s and read as "the images are not loading". An older client already shows a null `frame_hfr` as no HFR.

The guide camera is focused by a READOUT loop, not an autofocus: `POST /equipment/guider/focus/start {exposure_sec (0.05–30), binning?}` (202; 400 bad params; 409 guider not connected / guiding or calibrating / polar alignment running / already running / the daemon refused its lease) takes the guider daemon's single-client PA-session lease and loops `capture_single_frame` → HTTP capture-fetch → star detection on the daemon, publishing `GuideFocusStatusDto { active, state: idle|running|stopped|error, exposure_sec, seq, latest {seq, captured_utc, hfr, stars, peak_adu, fwhm}, best_hfr, best_seq, recent[≤240], error, consecutive_failures, has_frame }` at `GET …/focus` and the rendered frame at `GET …/focus/frame` (`X-Frame-Seq`). The loop ends in `error` after 5 consecutive failed frames. `POST …/focus/stop` is 204 once the in-flight frame has drained (≤ exposure + 30 s) so the daemon never owes a `SingleFrameComplete` to a listener that is gone. Polar alignment's Start stops a running focus loop first (same lease). No WebSocket events: the client polls status + frame the way §64 Live View does.

`POST /equipment/camera/connect` answers 409 `guide_camera_in_use` (now the `reason` `guide-camera-in-use`: see the 2026-12-26 #1847 entry) when the device is the connected guider's own camera (the profile's `phd2.guider_camera` choice string embeds `[host:port/N]`; matched on host name OR IP, port and device number, loopback spellings equal). `?force=true` overrides.

**Reasoning:** the Smart Focus pane needs the whole V-curve, the fit and a picture, and a client that opens mid-run or reconnects cannot rebuild those from events it missed — one snapshot endpoint plus events-as-triggers is simpler and self-healing. The confirmation frame costs one exposure and turns "predicted HFR 1.42" into a measurement the user can see. For the guide camera, Ara deliberately never opens the device itself: on an OAG or a guide scope it is the guider daemon's camera, and two Alpaca clients on one sensor is exactly how guiding broke when the guide camera was connected as the main camera to focus it — the same reason the connect guard exists. Borrowing frames through the guider (the §45 capture-fetch path) means the daemon stays the only client, the lease keeps the two routines from interleaving captures on one socket, and a guide scope's manual helical focuser gets what it actually needs: a live HFR readout, a trend and a best-so-far, not a sweep. The guard is a 409 with a stable title rather than a silent refusal so the chooser can explain and offer the Smart Focus pane.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1autofocus~1state`, `…~1autofocus~1frame`, `…~1autofocus~1cancel`, `…~1equipment~1guider~1focus~1start`; `Contracts/AutofocusRunDtos.cs`, `Contracts/GuideFocusDtos.cs`, `Services/AutofocusRunTracker.cs`, `Services/GuideFocusService.cs`, `Services/CameraConnectGuard.cs`, `Contracts/WsEvents/WsEventCatalog.cs`.

**Related:** §59.12, §59.15, §45 capture-fetch, §64 Live View, §76.3 Setup checklist; tests `AutofocusRunRecordTest`, `GuideFocusServiceTest`.

---

## WebSocket wire protocol (`/api/v1/ws`)

Written from the code when `openapi.yaml` became a generated snapshot (#1131, 2026-10-01): OpenAPI 3.1 cannot express WebSocket endpoints, so this section is the contract for independent clients. Sources: `Endpoints/WebSocketEndpoints.cs`, `Endpoints/WsClientConnection.cs`, `Services/PlaceholderWsServices.cs`, `Services/ClientSessionService.cs`, and the token catalogue `Contracts/WsEvents/WsEventCatalog.cs` (which `GET /api/v1/ws/catalog` also serves). Where the original §60.9 design went further than the code, that is said explicitly as *design intent*.

```
Endpoint:   ws://{host}:{port}/api/v1/ws        (not /api/v1/stream)
Version:    X-Ara-WS-Version: 1 header, or ?ws_version=1 for browser clients
            (the header wins when both are present). Missing or wrong → the
            upgrade is refused with HTTP 426 + a Problem body; no socket exists,
            so no close code is involved.
Frame size: Kestrel/WebSocket defaults; no Ara-specific cap today
            (design intent: 1 MB).
Compression: none; the server does not opt in to permessage-deflate
            (design intent).
Heartbeat:  server WS ping every 30 s (KeepAliveInterval); the socket is
            closed if nothing arrives within 60 s (KeepAliveTimeout).
            Design intent for clients: close + reconnect (§32 modal) after 90 s
            with no server activity.

Resume protocol — optional FIRST client message after the upgrade:
  { "resume_token": "<last seen seq, base-10>" }
  The token is the last `seq` the client saw (v0.x; an opaque token with a
  time window tied to GET /api/v1/server/state is design intent). Replies:
  { "resumed": true,  "missed_events": n, "last_event_id": "<seq>" }
      → the missed events (≤ 1000, the in-memory replay window) are then
        sent as ordinary events
  { "resumed": false, "code": "resume_token_invalid", "reason": "..." }
      → not a non-negative integer; the connection continues as fresh
  { "resumed": false, "code": "resume_token_expired", "reason": "..." }
      → older than the 1000-event window, or newer than the server's current
        seq (daemon restarted); the connection continues as fresh — the
        socket is NOT closed; rehydrate with GET /api/v1/server/state
  { "resumed": false }  (no code)
      → JSON whose resume_token is absent, empty or whitespace ({} works as an
        explicit "fresh, please"); fresh subscription.
  No reply at all, fresh subscription, when the first message is not a resume
  request: malformed JSON, a binary frame, a first message over 16 KB, or the
  client sending nothing within the 5 s resume window. Clients must not
  wait for a resume reply unless they sent a resume request.

Event envelope (every server-sent message, WsEventEnvelopeDto):
  { "type": "frame.complete", "ts": "2026-05-23T19:14:33.123Z",
    "seq": 1234, "payload": { ... } }
  `seq` is a monotonic int64 per server boot and doubles as the resume token.
  There is no `id` field.

Close codes the server sends:
  1000 — normal closure (shutdown: "server closing")
  4004 — single-client policy: another client took over (§27,
         ClientSessionService.TakeoverCloseCode)
  Everything else the client sees is the framework's (1001 going away,
  1011 internal error, keep-alive expiry). Design intent, not emitted:
  1009 frame too large, 1012 restart imminent (the `server.restart_imminent`
  event exists; the close does not), 4001 auth, 4002 resume expired (it is a
  JSON reply, above), 4003 version mismatch (it is a 426).

Backpressure: a bounded per-subscriber buffer of 1000 events, drop-oldest when
full (PlaceholderWsServices.PerSubscriberCapacity). A slow client loses the
oldest events and catches up via the resume protocol on its next connect;
it is not closed (design intent: close 1011 `client_too_slow`).

Sequence-run event ORDERING contract (§60.9):
  * A run's terminal event (sequence.complete / .stopped / .aborted / .failed)
    MAY arrive without a preceding sequence.started — an abort or stop that
    lands between run acceptance and the worker executing skips the (would-be
    misleading) started event. Do not assume a strict started → terminal pair.
  * sequence.progress never arrives after the same run's terminal event: the
    server seals and drains its progress publisher before every terminal emit.
    Progress events are coalesced under load (at most one publish in flight;
    bursts collapse to a trailing publish with the freshest state), so treat
    each progress payload as a snapshot, not a delta.
  * instructions_completed / instructions_total count SEQUENCE INSTRUCTIONS
    (tree leaves), not camera exposures (renamed from frames_* while the wire
    had no external consumers, §60.9).

Camera exposure lifecycle (CameraService.ExposeAndDownloadAsync — the one
device round-trip every capture takes: Take One, sequence lights/flats/darks,
the §59 autofocus probe, the §28 plate-solve capture; NOT the §64 Live View
loop, whose sub-second frames would flood the stream):
  camera.exposure_started  { frame_id, exposure_sec, started_utc, kind,
                             filter_name? }
      kind = lower-cased image type ("light" | "flat" | "dark" | "bias" |
      "snapshot" | "darkflat") for a frame that will be catalogued, or
      "analysis" (autofocus probe) / "plate-solve" for one that is not.
      Published AFTER the driver accepted StartExposure, so a rejected
      exposure never announces.
  camera.exposure_complete { frame_id, exposure_sec, started_utc, kind,
                             elapsed_ms }
      The pixels are downloaded — the camera's USB/IO is free. elapsed_ms is
      shutter-open → pixels-in-hand on the daemon clock (the download is
      INSIDE it). For a catalogued frame, frame.complete follows once the
      FITS is written and registered.
  camera.exposure_failed   { frame_id, kind, reason }
      Device timeout (no ImageReady within the wait bound), disconnect or
      supersede mid-exposure, caller cancellation ("cancelled"), a REST abort
      (POST /equipment/camera/exposure/abort, "aborted": reported at once, no
      equipment.fault) or a thrown device fault. Every started is followed by exactly one complete OR
      failed for the same frame_id. A frame the §29 pre-capture check refuses (no
      storage disk, disk full under abort/pause) gets a failed with NO started
      before it, the reason in the user's words (#1450); a client timer should still age out on
      its own (exposure + ~2 min) in case the WS link dropped in between.
      Clients should stamp the exposure start on their OWN clock at receipt:
      started_utc is informational (the two clocks can disagree, §31).

Guider step stream (GuiderService, one event per guide frame while the guider
is connected, straight from its GuideStep events):
  guider.step { frame, time_sec, ra_raw_px, dec_raw_px, ra_arcsec?,
                dec_arcsec?, ra_duration_ms, dec_duration_ms,
                pixel_scale_arcsec?, star_mass?, snr? }
      Distances are the star's offset in guide-camera pixels (NINA's sign
      convention, RA negated from PHD2's raw value); the arcsec pair and
      pixel_scale_arcsec are present once the guider has reported its pixel
      scale. Pulse durations are signed: negative = East (RA) / South (Dec),
      PHD2's own graph convention. A non-finite reading (lost star) is null,
      never NaN. The windowed RMS stays on GET /equipment/guider
      (rms_total/ra/dec in px, rms_*_arcsec when the scale is known;
      frames taken while the guider settles are left out, #1749).
  guider.operation_complete { operation_id, operation, ok, error? }
      #1156 — the terminal status behind every guider 202 (operation =
      guider.start | guider.stop | guider.dither), bound to the 202's
      operation_id. ok:false is the guider saying no or a fault; error is
      "refused" (not guiding, already stopped), a named refusal — "the
      guider is calibrating", "the guider is paused" (2026-10-18: the
      sequencer parks on these instead of restarting guiding) — or the
      guider's own message when the dither RPC errored; anything else is
      the fault's text.
  guider.dither_complete { ok, operation_id?, error? }
      #1156 — one per dither, REST (operation_id set) or sequencer-driven
      (no id), published after SettleDone or the settle failsafe: ok is the
      SETTLE verdict, error the daemon's text or the timeout sentence, or
      the refusal text above when no dither was sent. A dither met by a
      lost star waits up to 20 s for it before it is sent or refused, so
      the terminal event can follow the 202 by that long.
  guider.event { kind, ... }   one per PHD2 session event other than a step —
      the things PHD2's own graph annotates. kind and its detail fields
      (omitted when PHD2 sent none):
        dithered            { dx_px, dy_px }
        settle_begin        (no fields) #2072 — a guide or dither settle starts; a
                            guiding start's follows guiding_started, before its first step
        settling            { distance_px, time_sec, settle_time_sec }
        settle_done         { status (0 = ok), error? }
        star_lost           { frame?, star_mass?, snr?, distance_px?, status?, error? }
        calibration_started | calibration_complete | calibration_failed { error? }
        calibrating         { direction, frame (= step), distance_px, dx_px, dy_px }  one per step
        guiding_started | guiding_stopped | paused | resumed | lock_position_lost
        guiding_assistant_progress { state }                 one per Guiding Assistant sample / backlash step
        guiding_assistant_done     { state, error? }         state = done | failed; figures via GET …/live/assistant
      A dither is drawn as dithered → (settling …) → settle_done; the client
      shades the settle window and marks the dither, exactly as PHD2 does.
  guider.pa_residual { id, status, started_utc, completed_utc?, sample_seconds,
                       target_seconds, frames, drift_arcsec_per_min?,
                       pa_error_min_arcmin?, uncertainty_arcmin?, reliable?,
                       hour_angle_hours?, dec_deg?, align_error_arcmin?,
                       align_ended_utc?, session_id?, reason?, above_align?,
                       dec_pulses_unanswered }
      #1311 — the polar alignment residual from the first 300 s of clean
      guiding of each guided run: status measuring (at the start, then every
      30 s of sample) → done | unavailable (reason). pa_error_min_arcmin is a
      lower bound. #2524: it is the star's drift in the stretches without a
      Dec pulse (30 s or more each, 120 s or more in all); sample_seconds and
      frames of a done run count those. Too few of them: unavailable, reason
      dec_pulses when there were Dec pulses and the quiet time is less than
      half of the clean guiding, else no_fit. #2525: above_align is absent
      when align_sigma_arcmin is above 2′ and above half of
      align_error_arcmin. dec_pulses_unanswered is always
      sent, and true only on a listed row from before #2524, whose figure
      counted the pulses: reliable is then false and above_align absent.
      #2103: a listed row (GET …/guider/pa-residuals) keeps the above_align
      it was published with; null on a row stored before the column.
      A dropped measurement re-publishes the previous result, or
      { status: "idle" }. The same object is runtime.pa_residual on
      GET /equipment/guider.
  profile.updated { section }
      #1644 — after any successful write under /api/v1/profile/<section>
      (a PUT, or the first-flip re-arm POST); section is the first path
      segment ("site", "optics", "filter-wheel", "safety", ...). A rejected
      write (4xx/5xx) publishes nothing. Another device refetches that
      section; the one that wrote may ignore it. #1807 — also when the
      daemon itself changes a client section outside those routes (time
      sync, plate solve, a connect-time fill, the flip executor, auto
      flats, the guider, the dome follower, the filter-wheel label mirror,
      storage configure), once per section whose ETag moved. A profile
      select and the daemon-only sections publish nothing.
  client_settings.updated { keys, updated_utc }
      #1644 — after a successful PUT or PATCH /api/v1/client-settings; keys
      are the top-level keys the write carried (PATCH: the patch's keys,
      removed ones included; PUT: the keys of the stored object) and
      updated_utc is the new stamp, equal to the updated_utc in the write's
      own response so the writer can tell its own event from another
      device's. A rejected write publishes nothing.
```

## 2026-10-19 — polar-align `binning` 0 = auto (#1133)

`PolarAlignSettingsDto.binning` (`GET`/`PUT /profile/polar-align`) gains the
value **0 = auto**, now the default (§45.12 "Binning: auto"): the server reads
the guide camera's frame size from the guider daemon once per run and picks the
§45.4 tier (≤ 2.5 MP → 1, ≤ 8 MP → 2, ≤ 16 MP → 3, else 4). 1–4 remain the
user's fixed override; `PUT` refuses anything else with 400. A profile.json
written before this keeps its explicit `1`. Nothing else on the wire changes:
the chosen binning is logged, not reported, because a run's binning is fixed at
its start and the client has nothing to do with it.

## 2026-10-20 — §36.10 solver database recommendation per camera (#1136, PR #1423)

**Endpoint(s) or area:** `POST /api/v1/data-manager/solver-recommendation` (new); `GET /api/v1/data-manager/packages` (two new solver ids `astap-d05`, `astap-d50`; `astap-d80` no longer `recommended` by default)

**Decision:** the request carries whatever the setup draft knows (`focal_length_mm`, `reducer_factor`, `sensor_width_px`/`sensor_height_px`, `pixel_size_um`, `guide_focal_length_mm`, `guide_pixel_size_um`, `guide_sensor_width_px`/`guide_sensor_height_px`, `guide_setup_type` = `oag` | `guide_scope`); every missing field falls back to the active profile, and a missing guide sensor is read from the connected guider (null → main camera only). The answer is one `packages` row per camera whose field is known (`role` = `camera` | `guide camera`, `fov_deg`, `band`, `package_id`/`package_name`/`size_bytes`/`is_installed`, or `too_narrow` + `reason`), deduplicated by package, with the headline `band` for the narrowest field. The ladder: W08 > 20°, G05 6–20°, D05 1–6°, D50 0.5–1°, D80 < 0.5°, nothing under 0.15°.

**Reasoning:** the profile does not hold the guide sensor and a draft is not yet a profile, so the client sends what it has and the daemon fills the rest; one row per camera lets the wizard queue two downloads for a guide scope and one for an OAG without the client knowing the ladder. `recommended` on the package list stays the main camera's pick (one flag per package, no camera context).

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1data-manager~1solver-recommendation`

**Related:** §36.10 of PORT_PLAYBOOK.md, PR #1423


## 2026-11-07 — Switch ports carry the device's step size: `step` on `SwitchPortDto` (#1680)

**Endpoint(s) or area:** `GET /api/v1/equipment/switch` (and every response that carries `SwitchDto.ports`): each port gains `step` (number, additive).

**Decision:** `step` is the port's ASCOM `SwitchStep`, read with the rest of the port snapshot the daemon already keeps for the sequencer's `SetSwitchValue.Validate`. `0` means unknown; older daemons omit it and clients read that as `0`. Clients snap a slider to `min + k × step` (rounded to the step's decimals; `k` stops at the last step at or below `max`, so a `max` off the grid is never sent) and give it one stop per step; a step that would make more than 1000 stops over the range is treated as unknown, and an unknown step keeps each client's previous rounding. A 0–1 port stays an on/off whatever its step. The write route doesn't validate against the step: the device stays the authority.

**Reasoning:** without it the client guessed (whole numbers over a range of 10 or more, else hundredths), so a slider could send 37 to a light box that takes steps of 10, and the device either refused it or stored something else than the label said.

**Spec ref:** `OpenAstroAra.Server/Contracts/EquipmentDtos.cs` (`SwitchPortDto`), `SwitchService.ProjectPorts`; client `SwitchPort.step`, `snapToSwitchStep` / `switchSliderDivisions`.

**Related:** #1680, #1651 (PR #1678); tests `SwitchServiceTest.ProjectPorts_carries_each_ports_step_to_the_rest_dto`, `switch_port_layout_test`, `simple_switches_window_test`.

## 2026-11-07 — A switch device's versions: `GET /api/v1/equipment/driver/switch/{id}` (#1651)

**Endpoint(s) or area:** `GET /api/v1/equipment/driver/switch/{id}` (new); `ISwitchService.GetDevice`.

**Decision:** answers a `DeviceDriverDto` (driver version, SDK version, firmware, serial number; each null when its Alpaca server doesn't report it) for one KNOWN switch, looked up by its id from the discovery record the switch service holds, from the same Alpaca management calls as `/driver/{type}`; 404 for an unknown id. `/driver/{type}` stays one device per type, so `/driver/switch` (the first remembered switch) is not what a client should ask for a given switch.

**Reasoning:** every other device window lists its versions in Simple Mode's Settings; switches are many at once (one per power box), which the per-type route, built on the single equipment selection, can't address.

**Spec ref:** `OpenAstroAra.Server/Endpoints/EquipmentEndpoints.cs` (`GetSwitchDriverAsync`, shared `DriverOfAsync`); client `deviceDriverProvider('switch/<id>')`.

**Related:** #1651 (PR #1678); test `DeviceDriverInfoTest.The_switch_route_answers_that_switchs_driver_by_its_id`.

## 2026-11-07 — Polar Align in three stages: coarse at Home, fine, three-point check


*(Superseded in part by the 2026-11-24 "Done chains" entry at the end of this log: no stage is started by name. One run measures, adjusts and, after Done, verifies; `stage` reads `align` or `verify`.)*
*(Superseded in part by the 2026-11-24 "timed RA turns" entry at the end of this log: the `coarse` stage is removed; the stages are `fine` and `check`.)*

> Superseded in two points by the 2026-11-08 entries below: the coarse stage now measures the axis with a seed turn instead of reading the camera's pointing at Home as the axis (#1727), and an unknown `stage` on `start` is a 400, not a 409.

**Endpoint(s) or area:** `POST /api/v1/equipment/polaralign/start` (optional body `PolarAlignStartRequestDto { stage? }`), new `POST /api/v1/equipment/polaralign/next`, `GET …/polaralign/status` (`PolarAlignStateDto` gains `stage`, `waiting_for_home`, `check_solves_done`, `check_result`), `GET`/`PUT /api/v1/profile/polar-align` (`seed_rotation_deg` default 30 → 60; new `check_step_deg` 30, `coarse_exposure_seconds` 3, `use_home` true), WS `polar_align.stage`, `polar_align.needs_home`, `polar_align.checked`; `started` and `progress` carry `stage`.

**Decision:** the routine is three stages the user walks through with `next`. **Coarse** (`stage: coarse`, the default): the mount goes Home (Find Home when `CanFindHome`, else state `homing` + `waiting_for_home` + `needs_home` until `next`), tracking goes off, and every main-camera solve (the Verify Position capture-and-solve, blind fallback on, `coarse_exposure_seconds`) is read as the RA axis itself and compared with the apparent pole — `progress` with `stage: coarse`; a rough readout (cone error is not removed) that shows how far and on which side. **Fine** (`stage: fine`): the §45 guide-camera routine as before, except a pointing within 3° of the pole (the mount at Home) is first slewed to Dec 85° so the two-point chord exists. **Check** (`stage: check`): Home, Dec 85°, three guide-camera solves with two RA turns of `check_step_deg` away from the meridian, `PolarAlignGeometry.FitAxisThreePoint` (the circle through three pointings — no commanded rotation, no mirror ambiguity), then state `checked` (terminal, like `failed`: a later Stop keeps it) with `check_result { altitude_error_arcmin, azimuth_error_arcmin, total_error_arcmin, cone_half_angle_deg, turn_mismatch_deg, fine_error_arcmin?, fine_delta_arcmin?, verdict, measured_at }`, the `checked` event, a `polar_alignments` row with outcome `checked` (which the #1311 cross-check and the tracking prior now read), and the lease released. `next` is 409 unless the routine waits on the user (`waiting_for_home`, or `adjusting`/`paused`); `start` is 409 for an unknown stage, or for `coarse` on a daemon without the main-camera solver. New error reason `home_failed`. A `stage` absent from `started`/`progress` is an older daemon's one-stage routine; clients treat it as `fine`.

**Reasoning:** #1591 — the two-point seed and the live loop can agree with each other and still be degrees off; a measurement that shares none of their inputs (fresh frames, Home, an exact three-point fit) says how good the alignment really is, and `fine_delta_arcmin` is the number the triage asked for. The coarse stage answers the first question of a night at a new site — which way, and how far — with the camera the user already focused. 60° for the turn: §45.16's own numbers (1.9× noise at 30°, 1.0× at 60°); from Home the tube spins about the axis line, so the turn cannot reach the pier.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1polaralign~1next`; `PolarAlignService.Stages.cs`, `PolarAlignGeometry.FitAxisThreePoint`, `MainCameraPointingSolver`.

**Related:** #1591, #1686 (the plate-solve routine this builds on), §45.16 (the 2-point call, now revisited for the check); tests `PolarAlignServiceTest` (`Coarse_stage_*`, `Check_stage_*`, `Next_*`), `PolarAlignGeometryTest` (`Three_point_fit_*`), client `polar_align_state_test` (stages), `polar_align_panel_test`.
## 2026-11-08 — Polar Align coarse stage measures the axis (seed turn) instead of reading the camera's pointing at Home as the axis (#1727)

*(Superseded in part by the 2026-11-24 "timed RA turns" entry at the end of this log: the `coarse` stage is removed; a main-camera measurement is the `fine` stage with `polar_align.camera` = `main`.)*

**Endpoint(s) or area:** `POST /api/v1/equipment/polaralign/start` (`stage: coarse`), `GET …/polaralign/status`, WS `polar_align.started` / `polar_align.stage` / `polar_align.progress` with `stage: coarse`.

**Decision:** the coarse stage runs the §45 seed-and-adjust routine on the main camera: Home (as before), the slew to Dec 85°, one RA turn of `seed_rotation_deg` with a main-camera solve at each end, the two-point axis fit, then the live loop with tracking off. Its states are now the fine stage's — `homing` → `seeding` → `adjusting`/`paused` — where before it went `homing` → `adjusting` and never slewed; a run started with `use_home: false` opens in `seeding`, not `adjusting`. The readout's meaning is unchanged (alt/az error of the axis), only its source: a measured axis, never a pointing. Two consequences for the other stages: the fine stage that follows a coarse stage goes Home again first (`polar_align.stage` with `stage: fine`, `state: homing`, then `seeding`) — the coarse turn and its tracking-off loop left the mount an hour angle from Home, and a second turn outward could reach a GEM's limit; with `use_home` on every fine start homes first too, so it opens in `homing` (a mount without Find Home is asked, `needs_home`, as in the other stages); with `use_home: false` a fine start begins from where the user put it (`seeding`). A check-only start with `use_home: false` opens in `checking`, never `seeding`. `POST …/polaralign/start` with `stage: coarse` is refused (409, the usual preflight) when the main camera is not connected, before the mount moves; an unknown `stage` is a 400, not a 409. `POST …/polaralign/complete` on a routine in the terminal `checked` state ends it: state `stopped`, `polar_align.stopped` published, no second session row (the check wrote its own); a `stop` there still leaves `checked` standing. With `use_home: false`, every stage after the first slews back to the run's start pointing before its turn (the turns never add up toward a limit). `check_result.fine_delta_arcmin` is the distance between the check's axis and the fine stage's last axis (alt and az both), not the difference of their sizes. `next` cancels a capture in flight, so the next stage starts at once; the live frame ids and `live_iterations` run on across the stages within one run. The check refuses a verdict (`polar_align.error` with `axis_fit_failed`) when the solved turns disagree with the mount's reported turns by more than 5° or the three pointings sit under 1° from the axis — three solves of one field must never read as "excellent". After a Home the user set by hand (no Find Home), the off-axis move is 5° of Dec relative to the mount's reported pointing, which is stale then. `PUT /api/v1/profile/polar-align` clamps `seed_rotation_deg` (5–120), `check_step_deg` (5–60) and `coarse_exposure_seconds` (0–60] into range instead of refusing the whole document (#1736: the app has no control for them yet); the coarse start also refuses (409) when the main optics are unset, before the mount moves — but only an explicit `stage: coarse`: a start that names no stage (Simple Mode, the Preflight pilot) begins at the fine stage instead when the coarse stage cannot run, and `started` says `stage: fine`. With `use_home` on, every fine start goes Home first (a mount without Find Home is asked, `needs_home`), so "Adjust again" after a check never turns further out. After the user's Continue on `needs_home` a `polar_align.stage` event (`state: homing`, `waiting_for_home` off) follows at once. `stop` clears `waiting_for_home`. The check's turn mismatch tolerates a 180° RA fold in the mount's reading (a synced mount reporting Dec past 90°). `polar_align.started` is published before the run begins, so it always precedes the run's own events (`needs_home` first of all). A new stage clears the previous stage's readout on the daemon too: `GET …/status` reports no `current_error_arcmin` (and no `last_frame`) between a stage's start and its first solve, and a Stop there writes a session row without a final error. The coarse preflight also refuses (or, unnamed, falls back to fine) when the main camera is busy with a live view or a sequence. After a hand-set Home the seed and check hints are the mount's RA at Dec ±85°, not its stale reading. The turn and rough-exposure knobs are clamped on every read as well as on PUT (`PolarAlignSettingsClamp`; a stored 0° turn from an older build can no longer reach the mount). `check_result.total_error_arcmin` is rounded before the verdict is chosen, so the two always sit in one band. Live frame ids count every frame of the run, failed ones included. `POST …/polaralign/complete` is refused (409) while the coarse stage runs — the rough readout is never recorded as a completed alignment; use `next` or `stop`. `GET /api/v1/profile/polar-align` returns the clamped knobs the daemon will use. Emergency Stop stops a running routine in any stage (it asks the service's `IsActive`, not a list of states). The coarse live loop solves each frame with one near look (no staged search, no blind fallback); only its two seed frames keep the blind fallback.

**Reasoning:** on the first real night the camera-as-axis zero sat 75′ from the fine stage's seed and the three-point check agreed with the fine stage; a camera is a degree off the axis at Home on an ordinary rig, and a readout shown to the arcminute must not carry that. No new fields on the wire — clients already render `seeding` for the fine stage and the Simple panel's phase text covers it (the clamped `GET /profile/polar-align`, the 409 for Complete in the coarse stage and the 400 for an unknown stage are the behaviour changes of this entry).

**Spec ref:** `PolarAlignService.Stages.cs` (`RunSeededAdjustAsync`, shared by `RunCoarseStageAsync` and `RunFineStageAsync`).

**Related:** #1727, #1591; test `PolarAlignServiceTest.Coarse_stage_homes_the_mount_measures_the_axis_with_a_main_camera_seed_turn_and_Next_moves_to_fine`.

## 2026-11-08 — Emergency Stop reports `mount_stopped`, not `park_requested` (#1672)

**Endpoint(s) or area:** `POST /api/v1/server/emergency-stop`, WebSocket `safety.action_taken` with `action: emergency_stop`

**Decision:** Emergency Stop no longer parks the mount. It sends AbortSlew and then Tracking off. `EmergencyStopResultDto.park_requested` becomes `mount_stopped`, the `safety.action_taken` payload changes the same way, and the failed-rung token `park` becomes `stop_mount`.

**Reasoning:** A park is a slew, and it runs the code that may be at fault. This is a breaking change inside `/api/v1/`, permitted within v0.x, and needs no shim: an older client reads the missing field as false and only drops its "mount told to park" line. An older client shows an unknown failed rung through its generic `{step} FAILED` text. The §35.4 unsafe-weather reaction still parks and keeps `park_requested`.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/components/schemas/EmergencyStopResultDto`

**Related:** PORT_PLAYBOOK.md §35.3 step 3, #1671

## 2026-11-08 — Out-of-step Guider: `out_of_step_reason` and the guider-out-of-step 409 (#1665)

**Endpoint(s) or area:** `GuiderStateDto.out_of_step_reason`; `POST /equipment/guider/darklibrary/build` and the defect-map build; `POST /equipment/guider/focus/start`; `polar_align.error`

**Decision:** `out_of_step_reason` is an optional field on the guider runtime: null when the Guider holds the active profile's settings, or when that is not known yet. While it is set, the dark library and defect map builds answer **409 `https://openastro.net/errors/guider-out-of-step`**, the focus loop answers 409, polar alignment fails with reason `guider_out_of_step`, and Start guiding ends with a failed `guider.operation_complete`. Each carries the same text. The 422 of `POST /equipment/guider/profile/push` is unchanged.

**Reasoning:** The field is additive and needs no version change. A client can show the reason before the user presses Start. A separate problem type keeps this apart from `guider-not-connected`.

**Spec ref:** PORT_PLAYBOOK.md §63.4

**Related:** #1661, #1664

## 2026-11-09 — The cooling fan is designated in the profile: `GET`/`PUT /profile/cooling-fan` (#1700)

**Endpoint(s) or area:** `GET`/`PUT /api/v1/profile/cooling-fan`, `CoolingFanDto`, `ProfileSnapshotDto.cooling_fan`

**Decision:** The profile names the switch that runs the camera's cooling fan by its `device_id` (Alpaca `UniqueId`) and `port_id`. Both null, or the field absent from an older profile, means no fan is designated and there is no interlock. A half-set designation is a 422. Profile sharing strips the field, because a `UniqueId` names the donor's own switch. The daemon never infers a designation from a device name.

**Reasoning:** Alpaca has no fan capability and ADR 0003 rule 2 forbids branching on a device name, so the choice has to come from the user. Two nullable fields keep one schema and one GET/PUT, like the other profile sections.

**Spec ref:** `Services/CoolingFanInterlock.cs`, `Services/SwitchService.cs` (`SyncFanToCoolingCameraAsync`)

**Related:** #1065, #1076, #1695

## 2026-11-09 — A profile switch changes the connected devices: select response, 409s (#1710)

**Endpoint(s) or area:** `POST /api/v1/profiles/{id}/select` (now `ProfileSelectResultDto`), `POST /api/v1/profiles` with `activate` true or absent, `DELETE /api/v1/profiles/{id}` of the active profile, `IEquipmentSelectionStore` (one remembered-device list per profile)

**Decision:** The select response is `ProfileSelectResultDto`: the former `active_id` and `profiles` plus `device_messages`, a list of `{device_name, message}` for each device with a problem. A device that fails does not fail the switch. Select, create-and-activate and delete-of-the-active-profile return 409 problem+json while anything on Rig Occupancy runs (#2141: a sequence that is not terminal, aborting included; polar alignment; centering), with the detail naming it ("a sequence is running — stop it before switching profiles"), and leave the active profile and the rig as they were. On success each runs the same device switch: Safety Monitor off first, then every device the new profile does not remember, then its remembered devices under their connect-on-boot toggles. Create and delete keep their response bodies, so a device problem on those paths is logged only.

**Reasoning:** A profile owns its devices. A simulated Safety Monitor left connected after a switch could park a real mount, and a device change under a run would pull equipment from it.

**Spec ref:** `Endpoints/ProfilesEndpoints.cs`, `Services/ProfileDeviceSwitch.cs`

**Related:** #1710

## 2026-11-09 — Filter focus offsets switch and the unattended shutdown default (#1667, #1712)

**Endpoint(s) or area:** `FilterWheelPolicyDto.use_filter_wheel_offsets` on the filter wheel policy; `unattended_shutdown_wait_minutes` in the safety policies

**Decision:** `use_filter_wheel_offsets` is a new boolean, default false. When true, a filter change moves the focuser once by `offset(new) - offset(old)` after the wheel lands, on REST and sequencer changes and on Alpaca and manual wheels. The default of `unattended_shutdown_wait_minutes` changes from 10 to 30 for a profile that does not store a value. A stored value is kept.

**Reasoning:** The offsets were read and shown but never applied, and the switch was not exposed. Ten minutes was too short for a user who has stepped outside.

**Spec ref:** `Services/FilterFocusOffset.cs`, `Services/UnattendedShutdownService.cs`

**Related:** #1667, #1712

## 2026-11-09 — Emergency Stop failed rungs, and frames on `sequence.progress` (#1738)

**Endpoint(s) or area:** `POST /api/v1/server/emergency-stop` (`failed_rungs`), WS `safety.action_taken`, WS `sequence.progress`

**Decision:** `failed_rungs` holds zero or more of these tokens: `abort_runs`, `halt_rotator`, `abort_exposure`, `stop_guide_focus`, `stop_bahtinov`, `cancel_autofocus`, `stop_polar_align`, `stop_centering`, `stop_end_night`, `stop_guiding_step`, `stop_position_check`, `stop_filter_offset_calibration`, `stop_rotation_assist`, `stop_live_view`, `stop_storage_copy`, `stop_guiding`, `stop_mount`, `flat_panel_light_off`, `cooler_off`. A device that is not connected is not a failed rung. `frames_captured` (int) is also on WS `sequence.progress`, with the same meaning as on the polled run state.

**Reasoning:** Clients read both fields, and neither was written down in full.

**Spec ref:** `Services/EmergencyStopService.cs`, `Services/SequencerService.cs`

**Related:** #1738

---

## 2026-11-09 — What a guider settings push did not land: `not_applied`; the Guider's limits at save (#1748)

**Endpoint(s) or area:** `GET /api/v1/equipment/guider/advanced` gains `not_applied` (`GuiderAdvancedViewDto`, new `GuiderNotAppliedDto`); `PUT /api/v1/profile/guider-advanced` refuses more values; the guider push (connect-time, `POST /api/v1/equipment/guider/profile/push`, both scopes). This changes the 2026-10-16 entry for the guider-advanced section.

**Decision:** the view is `{connected, current, ra_algorithms[], dec_algorithms[], not_applied[{setting, reason}]}`. `setting` is the name the imager sees, `reason` plain text; for a refusal it is the Guider's own message. The list holds the latest push only, each push replaces it, and it is empty when nothing failed, when no push has run and when the Guider is not connected. A refused message from the push is logged and listed, and raises no notification.

The PUT answers 400 outside these limits (`GuiderAdvancedLimits`): search region whole, 7–50; mass change threshold above 0, at most 1 (a fraction on the wire); min and max star HFD each above 0, min strictly below max when both are set; tolerate-jumps threshold and dither scale above 0, at most 100; backlash pulse 20–8000, floor at least 20 and at most the pulse, ceiling at most 8000 and at least the pulse, floor at most ceiling; variable delays whole seconds, short 0–10, long 0–120, short at most long (0 is now allowed; null still means unset); RA algorithm one of Hysteresis, Lowpass, Lowpass2, Resist Switch, Predictive PEC, ZFilter; Dec algorithm the same list without Predictive PEC. Names are checked after trimming.

The push applies the same limits to values already saved: a bad value is left out of its group and listed, and the rest of the group is sent. An inconsistent backlash group goes whole, which replaces the earlier log-only skip of an enable with no pulse. The variable delay group also goes whole when any of its values is bad, because the guider takes the three together, and a min and max star HFD that conflict are both left out. Aggressiveness resolves per axis after any `set_algo` in the same push, from `get_algo_param_names`: `aggression` or `reactiveWeight` as Ara's 0..1 fraction, `aggressiveness` as the fraction × 100, none of these with other names present not sent and listed. A question that failed, or only `algorithmName` back, sends `aggression` as before.

**Reasoning:** an imager with one refused setting got a false Critical on every connect, an aggressiveness change did nothing on four algorithms, and one bad value cost its whole message. The limits are the Guider's own. They are declared in the Equipment project because the push lives there and the Server project maps onto them.

**Spec ref:** `GuiderAdvancedLimits`, `PHD2Guider.ResolveAggressiveness`, `PHD2Guider.LastPushNotApplied`, `GuiderLiveService.GetAdvancedAsync`

**Related:** #1364, #1592

---

## 2026-11-10 — Stop the focuser: `POST /equipment/focuser/halt`; each-night guider calibration in plans (#1542, #1716)

**Endpoint(s) or area:** new `POST /api/v1/equipment/focuser/halt` (202); `CalibrateEachNight` on the Start Guiding instruction; `RecalibrateGuider` on the Meridian Flip trigger; diagnostic `guider.calibration.failed`.

**Decision:** the halt has the rotator's shape: the 202 means the stop reached the driver, and a focuser that is not connected answers 409 `focuser-not-connected` (since #2366; see the entry of 2026-12-29). Both new sequence fields default to false, so a body without them behaves as before. Simple Mode sets both. `CalibrateEachNight`: the night's first start (a night starts at local noon) recalibrates, later starts that night reuse the calibration. `RecalibrateGuider`: guiding comes back after the flip on a new calibration, unless `meridian_guider_recal` is `skip`. When a calibration fails, the daemon calls the Guider's `restore_calibration` and guides on the earlier calibration. The diagnostic `guider.calibration.failed` (yellow) stays open until a calibration works. With nothing to restore, or a Guider without the call, the start fails and the run pauses awaiting the user.

**Reasoning:** the Guider erases its calibration before it calibrates, so a failed run left none. An unattended plan should not end the night for that.

**Spec ref:** `GuiderService.RecalibrateAndGuide`, `GuiderService.StartGuidingCalibratedTonight`, `MeridianFlipExecutor.MeridianFlip`, `FocuserService.HaltAsync`

---

## 2026-11-11 — The camera status names its own dew heater: `dew_heater` (#1663)

**Endpoint(s) or area:** `GET /api/v1/equipment/camera` gains `dew_heater` (`CameraDto`, new `DewHeaterDto`).

**Decision:** `dew_heater` is `{device_id, port_id}` (the heater switch's Alpaca UniqueId and the port's id) or null. It is additive: a client that does not know it ignores it, and a body without it reads as null. The daemon fills it while the main camera is connected and a connected switch carries the same serial after `_SN_` in its UniqueId and a port named `DewHeater` (`ZWO_SN_x` with `ZWO_DEW_SN_x`, the ToupTek family's `TOUPTEK_THERMALSW_SN_x`, `PLAYERONE_SW_SN_x`). A missing serial on either side, no such port, a switch that is not connected, or a failed switch-list read gives null; the status itself never fails for it. Only the main camera is paired, never the guide camera, and never by name or order. The level, range and write permission stay on the switch list, and a write goes through `POST /equipment/switch/{id}/value`; the camera adds no write path.

**Reasoning:** the heater is a separate Switch device and nothing said which camera it belongs to. Pairing by serial does not depend on the order devices were found in.

**Spec ref:** `Services/DewHeaterPairing.cs`, `Endpoints/EquipmentEndpoints.cs` (`GetCameraWithHeaterAsync`), `OpenAstroAra.Test/DewHeaterPairingTest.cs`

**Related:** #1651, #1065

---

## 2026-11-11 — Adding devices to a fresh AlpacaBridge: `GET /equipment/alpacabridge/catalog`, `GET …/cameras`, `POST …/devices` (#1580)

**Endpoint(s) or area:** new `GET /api/v1/equipment/alpacabridge/catalog?host=&port=`, `GET /api/v1/equipment/alpacabridge/cameras?host=&port=&vendor=`, `POST /api/v1/equipment/alpacabridge/devices?host=&port=`. The paths follow `guider/alpacadevicenames`: the AlpacaBridge the Connect screen found is `host` and `port` in the query, validated like every management call (non-empty host, a valid host name or IP, port 1..65535; else 400).

**Decision:** the daemon forwards to AlpacaBridge's management routes and keeps nothing. `catalog` → `200 {"device_types":[{"device_type":"camera","drivers":[…]}]}`: the `devicecatalog` drivers whose `available` is true, grouped by device type in the order first seen, each driver exactly as AlpacaBridge sent it (its camelCase keys and field schema are not renamed). A read that fails, a server that is not an AlpacaBridge, or one without the catalog answers `200` with an empty list (best-effort like the name lookup): the client offers Add your devices only when the list is not empty. `cameras` (`vendor` is a short token, else 400) → `200 {"cameras":[{"index","name","serial"}]}`; a vendor with no lister (AlpacaBridge answers a non-zero `ErrorNumber`) or any failure is an empty list. `devices` takes AlpacaBridge's flat body (`vendor`, `deviceType` and the catalog field keys; both required, else 400) and sends it to `configuredevice` unchanged; the body is never logged. Zero `ErrorNumber` → `200 {"message","warning"?}` (AlpacaBridge's text; `warning` is what follows its "Device registered successfully. Warning: " lead). A non-zero `ErrorNumber` → `422` problem `alpacabridge-refused` whose detail is AlpacaBridge's message (the hardware-allowlist refusal comes as its own HTTP 400, same path). No usable answer (refused connection, timeout, a body that is not an Alpaca envelope) → `502` problem `alpacabridge-unconfirmed`: the device may or may not have been added. This is the one place the management client is loud; the reads stay best-effort. The add waits 30 s (the reads keep 3 s); the 1 MiB response cap stays. Basis: registering a device can open the vendor SDK, so ten times the read cap; nothing measured it yet: rig check pending with the board (time a ZWO camera add on the Pi's AlpacaBridge). Secrets: values of top-level body keys that sound secret (password, key, secret, token, psk) are blanked out of AlpacaBridge's message before it reaches a problem, and nothing about the body reaches a log. `POST …/devices` is a mutating `/api/v1` route, so a stale `X-Ara-Session` is refused with 409 by the existing guard.

**Reasoning:** a fresh rig has an AlpacaBridge with no devices and Retry detection cannot help; the add must be an Ara route because the client cannot always reach the bridge and Ara keeps no device facts. The attached camera fills `serialNumber` and `cameraName` (what AlpacaBridge's own web picker saves: the entry then binds by serial), not `cameraIndex`.

**Spec ref:** `Endpoints/AlpacaBridgeSetupEndpoints.cs`, `Services/AlpacaManagementClient.Setup.cs`, `Contracts/EquipmentDtos.cs` (`AlpacaBridgeCatalogResponseDto`, `AlpacaBridgeCamerasResponseDto`, `AlpacaBridgeAddDeviceResponseDto`); tests `AlpacaBridgeSetupTest`; mock `design/preview/alpacabridge-add-devices-mock.html`.

---

## 2026-11-17 — `GET /equipment/guider/alpacadevicenames` answers `serials` (#1580)

**Endpoint(s) or area:** `GET /api/v1/equipment/guider/alpacadevicenames?host=&port=` (one optional field on the existing response).

**Decision:** the response gains `serials`: `"type/N"` → the device's serial number (additive, like `unique_ids`; entries the server reports no serial for are left out; absent on an older daemon, which the client reads as no serials). The daemon takes it from the entry's `Config.serialNumber` that an OpenAstro AlpacaBridge already reports.

**Reasoning:** the add-your-devices list hides a camera the bridge already offers. Two cameras of one model have the same name, so the name cannot tell them apart; the serial can. The client falls back to the name only when either side has no serial.

**Spec ref:** `Contracts/EquipmentDtos.cs` (`AlpacaDeviceNamesResponseDto.Serials`), `Services/AlpacaManagementClient.cs` (`SerialsOf`), `Endpoints/EquipmentEndpoints.cs` (`GetAlpacaDeviceNamesAsync`); test `AlpacaManagementClientTest`.

---

## 2026-11-11 — Preference sync through the rig: `PATCH /client-settings`, `profile.updated`, `client_settings.updated` (#1644)

**Endpoint(s) or area:** `PATCH /api/v1/client-settings`; WebSocket `profile.updated`, `client_settings.updated`.

**Decision:** the existing `ClientSettingsDto` resource gains a top-level-key merge on the same path, as `PATCH` with the same `{ "settings": { ... } }` body as the `PUT`. Only the given top-level keys change (the value is replaced whole, not deep-merged); a key whose value is JSON `null` is removed; every other key is left alone. It takes the same write gate as the `PUT`, applies the object-only check (400) and the 256 KiB cap (400) to the merged result, writes with the same temp-file rename, and answers 200 with the stored object and its new `updated_utc`. The `PUT` is unchanged. The two WebSocket events are documented in the WebSocket section above; neither carries the preference values, only what changed. `profile.updated` is published by an endpoint filter on the whole `/api/v1/profile` group, so a section added later is covered without extra code; daemon-internal profile writes (calibration stamps, the connect-time identity record) are not client edits and publish nothing (superseded in part by #1807 slice B: a daemon write of a section a client can load does publish, see the #1807 entry of 2026-11-20).

**Reasoning:** two devices saving different keys at the same moment must both land, which a read-modify-replace on the client cannot guarantee. The merge runs inside the daemon's write gate. The `updated_utc` in the event lets the device that wrote skip the refetch of its own save. An older daemon answers 404/405 to the `PATCH` and sends neither event; the client then keeps its preferences local.

**Spec ref:** `Services/ClientSettingsService.MergeAsync`, `Endpoints/ClientSettingsEndpoints.cs`, `Endpoints/ProfileEndpoints.PublishUpdatedAfterWrite`, `Contracts/WsEvents/WsEventCatalog.cs`

---

## 2026-11-11 — Tonight's progress: `last_result` on the polar-align state, `permanent_pier` on the site block (#1565)

**Endpoint(s) or area:** `GET /api/v1/equipment/polaralign/status` (`PolarAlignStateDto`); `GET`/`PUT /api/v1/profile/site` (`SiteSettingsDto`).

**Decision:** `PolarAlignStateDto` gains `last_result { error_arcmin, completed_utc }`, null until a routine has stopped or finished with an error reading. The daemon keeps it in memory for the boot, so a restart clears it (a restart may mean the mount moved); a new run does not clear it, and a routine that never produced an error reading (a stop before the first solve, a failed run) or was stopped in the rough stage (its readout is not an alignment; Done there is accepted only inside the profile tolerance, #1875, and then records it) leaves the previous value. `SiteSettingsDto` gains `permanent_pier` (bool, default false, so an older `profile.json` and an older client body still parse; an older client's PUT carries no `permanent_pier`, so it writes false: the PUT is a plain replace, as for any defaulted field a client predates). The focus half of #1565 needs no daemon change: `GET /api/v1/autofocus/state` already carries the last run's state and `completed_utc`.

**Reasoning:** the client decides "polar aligned tonight" and "focused tonight" from the rig instead of its own memory, so a relaunch or a second device agrees. The observing-night rule (local date minus 12 h) stays in the client, which knows the user's clock. `permanent_pier` follows the profile so every device and a reinstall skip polar alignment on an observatory mount.

**Spec ref:** `Services/PolarAlignService.RecordLastResultLocked`, `Contracts/EquipmentDtos.cs` (`PolarAlignLastResultDto`), `Contracts/ProfileDtos.cs` (`SiteSettingsDto.PermanentPier`)

---

## 2026-11-13 — Focuser zero and travel calibration through the driver's actions: `POST /equipment/focuser/setzero`, `…/calibrate`, `…/calibrate/abort`; `can_set_zero`, `can_calibrate`, `calibration` (#1856)

**Endpoint(s) or area:** new `POST /api/v1/equipment/focuser/setzero`, `POST …/calibrate` and `POST …/calibrate/abort` (202 + `OperationAcceptedDto`); `FocuserCapabilitiesDto` gains `can_set_zero` and `can_calibrate`; `FocuserStateDto` gains `calibration`.

**Decision:** ASCOM's focuser interface has no zero and no calibration, so each route calls one Alpaca driver action: `SetZero`, `Calibrate` and `AbortCalibration`. The daemon reads the driver's `SupportedActions` on connect, matching names case-insensitively. `can_set_zero` is true when the focuser is absolute and lists `SetZero` (a relative focuser has no position to zero). `can_calibrate` is true when the driver lists both `Calibrate` and `CalibrationStatus`. `calibration` comes from `CalibrationStatus` on each refresh, only on a focuser that can calibrate: `calibrating`, `calibrated` or `not_calibrated`; null when it cannot calibrate or the driver answers something else or fails. A route answers 409 Problem with the reason in `detail` when the focuser is not connected, when the driver does not offer the action, or, for `setzero` and `calibrate` only, while the focuser moves, compensates backlash or calibrates. `calibrate/abort` is never refused for motion. A zero clears the daemon's backlash offset. Standard Mode's Focuser panel and Simple Mode's Focuser window in Settings both offer the two actions.

**Reasoning:** the actions are named by the drivers that offer them (AlpacaBridge's ZWO EAF, ToupTek AAF and iOptron iEAF for `SetZero`, the Celestron focuser for the calibration set), and ADR 0003 rule 2 says to decide from what the driver lists, not its name. The refusals are state conflicts the client can explain, so they are 409, not 500. A zero or a calibration in the middle of a move would leave the reported position meaningless, so those wait; a stop must always get through.

**Spec ref:** `FocuserService.SetZeroAsync`, `FocuserService.CalibrateAsync`, `FocuserService.AbortCalibrationAsync`, `FocuserService.ReadCalibration`, `EquipmentEndpoints.StateConflictAs409Async`, `Contracts/EquipmentDtos.cs` (`FocuserCapabilitiesDto`, `FocuserStateDto`)

---

## 2026-11-16 — The rig's Polar Aligner: `GET /equipment/polaraligner`, `POST …/stop`, `POST …/home`; `stop_polar_aligner` (#1972, #1973)

**Endpoint(s) or area:** new `GET /api/v1/equipment/polaraligner` (`PolarAlignerDto`, `PolarAlignerCapabilitiesDto`), new `POST /api/v1/equipment/polaraligner/stop` and `POST …/home` (202 + `OperationAcceptedDto`, `Idempotency-Key` header); `POST /api/v1/server/emergency-stop` `failed_rungs` gains `stop_polar_aligner`.

**Decision:** a Polar Aligner is a connected Alpaca Switch, or the connected Telescope, whose driver lists `PolarAlign:Info` in `SupportedActions` (any letter case; read once per connect). No profile field names it: a Switch wins over the mount, and among several such switches the lowest `UniqueId` (ordinal) wins. `GET` always answers 200: `present` false (every other field null or false) when no connected device offers the actions. Otherwise `carrier` is `switch` or `mount`, `device_id` the switch's UniqueId (null for the mount), `name` the device's name. `capabilities` comes from `PolarAlign:Info` (read once per connection; null when it fails); `drivable` is true when Info lists tier 1 and describes both axes; `not_drivable_reason` is `device_runs_its_own_loop` (tier 2 only, or an axis missing), `info_unreadable`, or null. `moving`, `azimuth_position_arcmin`, `altitude_position_arcmin`, `azimuth_fault` and `altitude_fault` come from `PolarAlign:Status` on each `GET`; a position or fault the device does not report, or a Status that fails, is null, never 0. A device failure never fails the `GET`. `stop` sends `PolarAlign:Stop` (both axes), `home` sends `PolarAlign:Home`; each answers 409 Problem with the reason in `detail` when no Polar Aligner is connected (`no Polar Aligner is connected`) or when the device refuses, carrying the device's text (for `stop`, superseded by the 2026-11-20 entry #2069: a Stop the device refuses followed by a still reading is confirmed and answers 202; `stop` answers 409 when the Stop is not confirmed). The emergency stop sends Stop to a present Polar Aligner right after its first mount stop; a failure adds `stop_polar_aligner` to `failed_rungs`, and no Polar Aligner is not a failure.

**Reasoning:** the interim PolarAlign actions are the only interface such devices offer until the ASCOM aligner interface is final, and ADR 0003 rule 2 says to decide from what the driver lists, not its name. A separate base is added for this job on purpose, so it wins over a mount that also offers the actions. The refusals follow the focuser action routes (409 Problem) while ADR 0022 is only proposed.

**Spec ref:** `Services/PolarAlignerService.cs` (`PolarAlignerService`, `IPolarAlignerService`), `Services/PolarAligner.cs` (`PolarAlignActionsAligner`), `SwitchService.ActionsFor`, `TelescopeService.MountActions`, `EmergencyStopService`, `EquipmentEndpoints` (`/polaraligner`), `Contracts/EquipmentDtos.cs` (`PolarAlignerDto`, `PolarAlignerCapabilitiesDto`)

**Related:** #1971, #1972, #1973

---

## 2026-11-16 — The Polar Align Routine drives the Polar Aligner: `correction` in the status, `polar_align.correction`, stop and resume, `polar_aligner_auto` (#1974, #1975)

**Endpoint(s) or area:** `GET /api/v1/equipment/polaralign/status` gains `correction` (`PolarAlignCorrectionDto`, null when the rig has no Polar Aligner Ara can drive or the run has not measured yet); new WebSocket event `polar_align.correction` with the same object on every change; new `POST /api/v1/equipment/polaralign/correction/stop` and `POST …/correction/resume` (202 + `OperationAcceptedDto`, 409 Problem when there is nothing to stop or resume); `GET/PUT /api/v1/profile/polar-align` gains `polar_aligner_auto` (default true).

**Decision:** in the live stages the routine turns the Polar Aligner after each measurement: one test move on each axis (+2′, or a quarter of the device's smaller `maxMove` when that is less, never under its resolution), then 80 % of the offset per axis, clamped to the device's `maxMove`, until the total error is inside `target_tolerance_arcmin`. `state` is `manual` (`polar_aligner_auto` off), `probing` / `moving` (with `axis` `azimuth` | `altitude` and the signed `arcmin` sent), `settling` (`seconds`), `measuring`, `converged` or `stopped` (`cause`, and `device_text` / `axis` when there is one); `moves` counts the moves sent. `arcmin` is in the wire convention: positive azimuth increases the azimuth coordinate (clockwise seen from above), positive altitude raises the axis. `cause` is one of `wrong_direction`, `wrong_scale`, `device_fault`, `not_calibrated`, `device_refused`, `diverging`, `timeout`, `link_lost`, `mount_tracking`, `mount_slewing`, `stopped_by_user` (extended by the 2026-11-20 entry #2069: `stop_not_confirmed`, `stop_confirmed`, `travel_limit`, `move_limit`; a stop is verified and may be owed). A stop sends the device Stop and leaves the routine running by hand; `converged` does not end the routine, and the motors correct again when the error leaves the tolerance. The `polar_alignments` table gains `aligner_moves` (NULL on older rows).

**Reasoning:** the client must tell a stopped move from a finished one, and say why in the device's own words. The numbers follow N.I.N.A.'s Polar Alignment Correctors plugin, so one device behaves the same under both clients: a +2′ test move, 80 % per correction, and a test move that must land between half and twice the size asked. For an axis whose `Info` does not set `backlashHandled` (absent reads as false) the floor is one fifth, not one half, because such a device loses part of a first move to its own backlash. A stop that comes from outside the routine (the Emergency Stop, `POST /equipment/polaraligner/stop`) marks the run `stopped_by_user` before the device is stopped, and `POST /equipment/polaraligner/home` answers 409 while a routine drives the Polar Aligner, from its first measurement with one until it is stopped (resting inside the tolerance counts, with or without a move made: the motors would correct the Home move away). The cause is a token in the state, not a Refusal: ADR 0022 has no code yet, and a stop is not a refused command.

**Spec ref:** `Services/PolarAlignService.Aligner.cs`, `PolarAlignGeometry.AlignerMove`, `Contracts/EquipmentDtos.cs` (`PolarAlignCorrectionDto`), `Contracts/WsEvents/WsEventCatalog.cs` (`PolarAlignCorrection`), `Contracts/ProfileDtos.cs` (`PolarAlignSettingsDto.PolarAlignerAuto`), `EquipmentEndpoints` (`/polaralign/correction/*`)

**Related:** #1971, #1974, #1975

## 2026-11-16 — Guider faults use `equipment.fault` and `equipment.fault_action_taken`; `guider.fault_action_taken` retired (#1588)

**Endpoint(s) or area:** WebSocket events `equipment.fault`, `equipment.fault_action_taken`; retired WS event `guider.fault_action_taken`.

**Decision:** the three guider faults (link down, guide camera dropped, guide star lost for more than the 30 s grace) now publish `equipment.fault` with `device_type: "guider"`, `device_name: "PHD2"` and `details` `link_down` | `equipment_disconnected` | `star_lost` (`kind` `disconnected` for the first two, `tracking_lost` for the third). The reaction is `equipment.fault_action_taken` with the shared verbs: `sequence_paused` (`paused_runs`), `recovered`, `gave_up` (abort: `terminal: "abort"`, `aborted_runs`, no park), `released`, `notify_only`, and a new `skipped` (`skipped_runs`) for `on_guider_lost: skip_target`. `guider.fault_action_taken` is removed from the catalog: its `auto_resume` and `runs_affected` payloads have no replacement; the resume shows as `recovered`. The `on_guider_lost` profile tokens do not change. A repeat guide-camera drop while the first fault is open adds nothing; a drop after the recovery is a new fault with its own fault-log row, and a flapping camera now starts a new episode per drop.

**Reasoning:** the guider had its own reaction and event, so its faults never reached the client's fault panel and chips, and "pause the runs, then resume the ones I paused" existed twice. Nothing in the client reads the retired event, so there is no compatibility shim.

**Spec ref:** `Services/FaultPolicyMatrix.cs` (`ResolveGuider`), `Services/FaultReactionService.cs` (`RunGuiderEpisodeAsync`), `Services/EquipmentFaultHub.cs` (`SubscribeRecovered`), `Services/GuiderService.cs` (`PublishFaultLocked`), `Contracts/WsEvents/WsEventCatalog.cs`

**Related:** #1588

---

## 2026-11-17 — Polar Corrector is renamed Polar Aligner; the Routine's side is the correction (#1971)

**Endpoint(s) or area:** `/api/v1/equipment/polarcorrector` (and `/stop`, `/home`) is `/api/v1/equipment/polaraligner`; `PolarCorrectorDto` and `PolarCorrectorCapabilitiesDto` are `PolarAlignerDto` and `PolarAlignerCapabilitiesDto`. `POST /api/v1/equipment/polaralign/corrector/stop|resume` is `POST /api/v1/equipment/polaralign/correction/stop|resume`; the status field `corrector` (`PolarAlignCorrectorDto`) is `correction` (`PolarAlignCorrectionDto`); the WebSocket event `polar_align.corrector` is `polar_align.correction`. The `failed_rungs` value `stop_polar_corrector` is `stop_polar_aligner`. The profile field `polar_align.polar_corrector_auto` is `polar_align.polar_aligner_auto`.

**Decision:** the device takes ASCOM's name. The draft interface `IAlignerV1` (Alpaca device type `aligner`) calls a polar device an Aligner whose `AlignerPurpose` is `PolarAligner`. What the Routine does with the device is the correction, so the Routine's routes, status field and event say `correction` and do not read "polar align aligner". The old routes, the old event name and the old profile key are dropped with no alias. A profile saved with `polar_corrector_auto: false` reads as the default (on). The two entries of 2026-11-16 above are rewritten with the new names, because the old names never shipped.

**Reasoning:** one name for the device in Ara, in the standard and on a driver's page. The old names existed on master for two days and in no release, so an alias would be code kept for nobody. The cost is that a daemon and an app built from master on 2026-11-16 or 2026-11-17 must be updated together; the changelog says so.

**Spec ref:** `Endpoints/EquipmentEndpoints.cs`, `Contracts/EquipmentDtos.cs`, `Contracts/ProfileDtos.cs`, `Contracts/WsEvents/WsEventCatalog.cs`, `Services/EmergencyStopService.cs`, `openapi.yaml`, `ws-events.json`

**Related:** #1971, #1988, #1989

---

## 2026-11-17 — Restart when idle says queued or restarting, and can be cancelled: `status`, `DELETE /server/restart-on-idle`, `pending_restart`, `server.restart_cancelled` (#1951)

**Endpoint(s) or area:** the 202 body of `POST /api/v1/server/restart-on-idle` becomes `RestartOnIdleAcceptedDto` (the `OperationAcceptedDto` fields plus `status`); new `DELETE /api/v1/server/restart-on-idle` (204, no body); `GET /api/v1/server/state` fills `pending_restart` while a request is queued; new WebSocket event `server.restart_cancelled` `{ reason, cancelled_utc }`.

*(Superseded in part by the 2026-12-25 "holds a restart when idle" entry at the end of this log: more than Rig Occupancy holds the restart, and work that starts inside the 2 s notice queues the request again.)*

**Decision:** `status` is `queued` when anything on Rig Occupancy holds the restart (#2141: a sequence run that is not terminal, so running, paused or aborting; a polar alignment; a centering), and `restarting` when nothing is on and the 2 s notice (`server.restart_imminent`) starts at once. A second POST while a request is pending reports the current state, not the first answer: `queued` while the request can still be cancelled, otherwise `restarting` (the notice has started; if a run starts inside the 2 s notice, the daemon waits for that run too, with `pending_restart` null and `DELETE` a no-op, and a repeat POST still answers `restarting`). While a request is queued, `pending_restart` carries its `reason`, `requested_utc` and `restart_on_idle: true` (`planned_at_utc` null); it goes back to null when the request is cancelled or its notice starts. `DELETE` cancels a queued request: the daemon does not restart when the run ends, `pending_restart` goes null and `server.restart_cancelled` is published once with the request's `reason`. With nothing queued, or once the 2 s notice has started, `DELETE` answers 204 and does nothing. "Restart now", its notice and the exit code 75 restart (ADR 0017) do not change.

**Reasoning:** the client must tell the operator whether the daemon is about to go away or is waiting for the run, and offer a way back from a request made by mistake. A cancel with nothing to cancel has already reached the state the caller wants, so it is a 204 no-op, not a 404 or 409: two clients that both press Cancel both succeed. Once the notice has started, clients are already told the daemon is going, so the cancel no longer applies. A paused run holds the restart because the operator may resume it (maintainer decision on #1865: any state that is not terminal), and an aborting run still saves its last frames, so it holds the restart until it is terminal.

**Spec ref:** `Services/PlaceholderServerStateService.cs` (`RestartOnIdleAsync`, `CancelRestartOnIdleAsync`, `RunIsOn`), `Services/RigOccupancy.cs` (`Holder`, `RegisterSession`), `ISequencerService.HasUnfinishedRun`, `Contracts/ServerStateDtos.cs` (`RestartOnIdleAcceptedDto`, `PendingRestartDto`), `Contracts/WsEvents/WsEventCatalog.cs` (`ServerRestartCancelled`), `ServerStateEndpoints` (`/restart-on-idle`)

**Related:** #1865, #1951

---

## 2026-11-18 — #1847 A declined request carries a declared `reason` (ADR 0022)

**Endpoint(s) or area:** the pointing endpoints: `POST /api/v1/platesolve/verify-position` (Check), `POST /api/v1/platesolve/frames/{id}/solve` and `POST /api/v1/platesolve/center`. First slice of #1847; the other endpoint families follow.

**Decision:** when the rig declines a request for a reason the user can fix, the answer is a 409 or 422 `application/problem+json` whose `reason` is one of the `RefusalReason` values in `openapi.yaml`, `title` is a human sentence (never a token) and `detail` is the English sentence. This slice declares eight causes: `no-camera`, `camera-busy`, `gate-stuck`, `storage-unavailable`, `center-in-progress` (`job_id`), `optics-not-set` (`missing`: a list of `focal_length` and `pixel_size`), `solver-not-set` and `capture-settings-unsupported`. Later entries add `end-night-in-progress` (#1901), `below-horizon-limit` (#2044), `mount-position-unverified` (#2070), `counterweight-limit` (#2073) and `mount-clock-not-verified` (#2071). Modules throw `RefusalException` with a cause from `RefusalCatalog`; `RefusalHandler` is the one place that writes the answer. Check's other `InvalidOperationException` is no longer a 409 `no-camera`: it is a 500, as for every other route. A 422 on Check and on solving a frame now carries a `reason`; Center's 409 moves its token from `title` (`center_in_progress`) to `reason` (`center-in-progress`). Supersedes the 409 part of 2026-11-11 #1786 and the 409 shape of 2026-10-06 #1149.

**Reasoning:** a client that picks the fix from the words of `detail` or from the status breaks when the sentence changes, and it cannot word the answer in the user's language. A declared token the app maps to its own sentence (English and pt-BR) and its own fix button does not. The old catch-all turned any fault of the capture path into "no camera", so a daemon bug sent the person to Camera settings; only a camera that is not there says `no-camera`. An app newer than the daemon gets a 422 without `reason`: it shows the daemon's `detail` and offers no fix button, since it does not guess one.

**Spec ref:** `Contracts/Refusals/` (`RefusalCatalog`, `RefusalException`), `Endpoints/RefusalHandler.cs`, `Program.cs` (the `RefusalReason` schema), `Services/VerifyPositionService.cs`, `Services/PlateSolveService.cs`. Tests `RefusalHandlerTest`, `PointingRefusalTest`; client `lib/services/refusal.dart`.

**Related:** #1847, #1786, #1149, ADR 0022

---

## 2026-11-17 — Focus settings tiers: `GET /autofocus/step-size`; Bahtinov and guide focus take the AF exposure when `exposure_sec` is omitted (#1544)

**Endpoint(s) or area:** new `GET /api/v1/autofocus/step-size`; `exposure_sec` is now optional on `POST /api/v1/bahtinov-focus/start` and `POST /api/v1/equipment/guider/focus/start`.

**Decision:** `step-size` answers `AutofocusStepSizeDto { step_size, source }`, the step the next sweep would use and where it comes from (`manual` | `measured` | `cfz` | `default`), from the same resolver the sweep runs, so Settings can show the derived value next to the stored override. A focuser that reports no step size, or that cannot be read, only leaves the `cfz` rung out. A start request that omits `exposure_sec` (or sends null) uses the profile's `autofocus.exposure_seconds`, clamped to the readout's range (0.05-30 s); with no profile value the old defaults hold (Bahtinov 1 s, guide focus 2 s). A request that sends `exposure_sec` is unchanged, including its 400 for a value out of range. The schema loses its `default` for `exposure_sec` and gains `null`.

**Reasoning:** exposure existed three times on the wire with three defaults; the client no longer repeats a default of its own, and the profile's AF exposure is the one source. An older client that always sends the field behaves as before.

**Spec ref:** `Services/BahtinovFocusService.cs` (`ExposureOrDefault`), `Services/GuideFocusService.cs` (`ExposureOrDefault`), `Endpoints/AutofocusEndpoints.cs` (`StepSizeAsync`), `Contracts/FocusCalibrationDtos.cs` (`AutofocusStepSizeDto`)

**Related:** #1544

## 2026-11-19 — #2070 An unverified mount position: `position_unverified` on the telescope runtime, `POST /equipment/telescope/confirm-home`, the `mount-position-unverified` refusal (ADR 0022)

**Endpoint(s) or area:** `GET /api/v1/equipment/telescope` (`runtime`); `POST /api/v1/equipment/telescope/slew`, `/park`, `/home`, `/moveaxis` (a polar-alignment lease move); new `POST /api/v1/equipment/telescope/confirm-home`; `POST /api/v1/equipment/polaralign/start`; the `RefusalReason` schema in `openapi.yaml`.

**Decision:** the daemon marks a mount's position **unverified** when the first read of a session reports AtHome while still (unless the last pose this process trusted for that device was a trusted Home), when that first read is more than 2° in Dec from the last trusted pose (a pose the mount had settled at; a session that ended mid-move keeps none), or, inside a session, when AtHome turns true or Dec jumps more than 2° between two still ticks with no Ara mount command or slewing tick in the last 30 s. It applies to every mount. The runtime carries `position_unverified` (bool, default false) and `position_unverified_reason` (`at_home_on_connect` | `pose_jump_on_reconnect` | `at_home_without_command` | `pose_jump_in_session`, null when trusted), read from the trust state at request time. While unverified, a slew (not a sync; `force` does not bypass it), a park, a find-home, a polar-alignment start and a polar-alignment lease move answer 409 `application/problem+json` with `reason` `mount-position-unverified` and the extension `position_unverified_reason`; the same check before a session's first position read answers `not_read_yet`. The sequencer's GoTo, Park, Find Home and meridian flip fail the instruction (no op fault); a refused sequencer Park stops tracking first, so the mount is not left tracking unattended. A sync, a pad move with no lease owner, Stop, tracking and Unpark are not checked. `POST /confirm-home` answers 204 and trusts the position again when the mount reports AtHome now; 409 when it is not connected or does not report AtHome. The flag is kept per device id in `{profileDir}/mount-pose.json`, so a reconnect or a daemon restart does not clear it; only `confirm-home` does. The safety and fault reactions stop the mount's motion (AbortSlew, which also ends any axis lease) and its tracking, and post a Critical notification, when their park is refused this way. The eleventh cause of the `RefusalReason` enum (after `below-horizon-limit`).

**Reasoning:** a mount with no absolute encoders (the iOptron HAE29C) wakes from a power loss reporting Home and Dec 90 wherever it points. A GoTo, Park, model Home or polar alignment from that false zero drives the tube to the wrong place (RC51, 2026-11-19: Polar Align slewed below the pole, and Home was a no-op). Parking by a wrong model can hit the tripod, so a refused safety park stops tracking instead. The extension is not named `reason`, which ADR 0022 keeps for the cause. A sensor zero search route waits for the AlpacaBridge contract (open-astro/AlpacaBridge#2420).

**Spec ref:** `Services/MountPoseTrust.cs`, `Services/MountPoseStore.cs`, `Services/TelescopeService.PoseTrust.cs`, `Services/TelescopeService.cs`, `Services/TelescopeService.Mediator.cs`, `Services/PolarAlignService.cs`, `Services/SafetyReactionService.cs`, `Services/FaultReactionService.cs`, `Endpoints/EquipmentEndpoints.cs` (`ConfirmHomeAsync`), `Contracts/EquipmentDtos.cs`, `Contracts/Refusals/RefusalCatalog.cs`. Tests `MountPoseTrustTest`, `TelescopePositionUnverifiedTest`, `RefusalHandlerTest`; client `lib/services/refusal.dart`, `lib/models/mount_status.dart`.

**Related:** #2070, #2048, #2044, #1847, ADR 0022, open-astro/AlpacaBridge#2420

---

## 2026-11-19 — #2044 `POST /equipment/telescope/slew` refuses a target under the horizon: `below-horizon-limit` (ADR 0022)

**Endpoint(s) or area:** `POST /api/v1/equipment/telescope/slew`; the `RefusalReason` schema in `openapi.yaml`.

**Decision:** a slew (not a sync) whose target is under the profile's horizon limit at its azimuth (the flat `default_horizon_altitude_deg`, or the custom skyline when `use_custom_horizon` is on) answers 409 `application/problem+json` with `reason` `below-horizon-limit` and the extensions `altitude_deg` and `limit_deg` (degrees), and dispatches nothing. `force` does not bypass it; it only bypasses `run_in_progress`, which keeps its `title` token. A profile with no site, or a failed altitude transform, lets the slew through. The tenth cause of the `RefusalReason` enum (after `end-night-in-progress`).

**Reasoning:** a GoTo under the horizon points the telescope at the ground or a building. The check is the one the Resume refinement and the re-center already used (`HorizonGuard`), so the three callers cannot disagree about where the horizon is.

**Spec ref:** `Services/HorizonGuard.cs`, `Services/MoveAdmission.cs` (`LimitRefusal`), `Services/TelescopeService.cs` (`SlewAdmittedAsync`; #2139), `Contracts/Refusals/RefusalCatalog.cs`. Tests `GotoHorizonRefusalTest`, `RefusalHandlerTest`; client `lib/services/refusal.dart`.

**Related:** #2044, #1847, ADR 0022

## 2026-11-19 — #2071 GoTo, Sync, Center and polar alignment wait for a verified mount clock: `mount-clock-not-verified` (ADR 0022)

**Endpoint(s) or area:** `POST /api/v1/equipment/telescope/slew` (GoTo and Sync), `POST /api/v1/platesolve/center`, `POST /api/v1/equipment/polaralign/start`; the `RefusalReason` schema in `openapi.yaml`. Not `POST /equipment/telescope/park` or `/home`.

**Decision:** after a time sync of medium or high trust (`client`, `gps-client`, `gps-mobile`; never `manual`), and on every mount connect, the daemon writes the mount's Alpaca `UTCDate` from the trusted time (a client sync carried on the monotonic clock, so it does not expire after the §31.1 hour; or, while the kernel reports the clock NTP-synchronised by a read-only `adjtimex` with `STA_UNSYNC` clear and `maxerror` within 2 s, the OS clock itself, so no client is needed after a daemon restart; an unsynchronised kernel clock is never trusted), reads it back and checks the mount: its `UTCDate` within 5 s of the synced time, its `SiderealTime` within 5 s of the LST computed for the profile's longitude, and its site within 0.01° of the profile's. A driver that cannot report `UTCDate` (not implemented) is checked by its `SiderealTime`; a `UTCDate` read that fails otherwise is not verified. Until the check passes, a GoTo, a Sync, a Center and a polar-alignment start answer 409 `application/problem+json` with `reason` `mount-clock-not-verified` and the English reason in `detail`, and no motion or sync command reaches the mount (the daemon still writes its `UTCDate`). A REST GoTo or Sync, or a Center, sent while a clock push is running (the app's time sync right after it connects) or a host clock step is about to start one waits for it, up to 10 s, as a sequencer GoTo and the meridian flip do, and is refused only if the check still fails (Center checks before its job is enqueued); when the push it waited for is still waiting for the mount to stop slewing (up to about 3 min) before it sets the clock, `detail` says so ("Ara is waiting for the mount to stop slewing before it sets the mount's clock"). A move that waited is sent to the mount connected when the wait ends, never to a device a reconnect replaced. Each mount reading (`UTCDate`, `SiderealTime`) is compared with the trusted time taken right after it, so a slow bridge's round trips do not count as clock error. With no NTP, a client sync over a day old stays trusted but logs a warning once a day (it drifts with the Pi's clock); the wire does not change. The check is redone after a host clock step and, while it fails, about every 30 s. Park and Home are never gated (iOptron parks and homes by encoder; safety, fault, shutdown and end-of-run parks must not wait). The twenty-second cause of the `RefusalReason` enum (after `first-flip-not-completed`).

**Reasoning:** on RC51 (2026-11-19) the §31 push corrected the Pi's clock but the mount kept the time AlpacaBridge had sent from the stale boot clock, 6 h 48 min slow, and every GoTo pointed about 102° away from its target. Ara's own sky maths read the Pi's clock, so nothing showed the error.

**Spec ref:** `Services/TelescopeService.MountClock.cs`, `Services/TimeSyncService.cs` (`TryGetTrustedUtc`, `TrustedTimeApplied`), `Services/KernelClockSync.cs` (`IKernelClockSyncProbe`), `Contracts/Refusals/RefusalCatalog.cs`. Tests `MountClockTest`, `MountClockRefusalTest`, `RefusalHandlerTest`; client `lib/services/refusal.dart`.

**Related:** #2071, AlpacaBridge#2419, AlpacaBridge#2426, #1847, ADR 0022

---

## 2026-11-19 — End Night: `POST /end-night`, `GET /end-night/status`, `POST /end-night/cancel`, `end_night.progress`, the `end-night-in-progress` refusal (#1901)

**Endpoint(s) or area:** new `POST /api/v1/end-night` (optional body `{ "shut_down_host": true }`, default true), `GET /api/v1/end-night/status`, `POST /api/v1/end-night/cancel`; the WebSocket event `end_night.progress`; the refusal cause `end-night-in-progress`. Slice 2 of #1901 (the daemon); the client screen is slice 3.

**Decision:** one daemon action puts the rig to bed, open to both shells (ADR 0009 rule 1; it is not the Emergency Stop, rule 3). `POST` answers 202 at once with the status and the work runs on the daemon, so it carries on when the client sleeps or loses Wi-Fi. The steps run in this order, each best-effort and reported as `pending`, `running`, `done`, `skipped` or `failed`: `abort_run` (aborts the run and waits, up to 60 s, until it is over so its Session is closed), `stop_guiding`, `find_home` (skipped when the mount cannot), `park_mount` (or stops tracking when it cannot park), `disconnect_devices` (filter wheel, focuser, rotator, flat panel), `warm_cooler` (the profile's ramp, then cooler off), `disconnect_camera` (skipped when the warm-up failed or was cancelled, so the cooler is never left cold), `notify`, `host_poweroff`. A step that fails is reported and the next safe step still runs. `host_poweroff` runs only when `shut_down_host` is true and the mount ended parked or with tracking off; otherwise it is `skipped` with the reason in `detail`. The status is `{ state: idle|running|complete|cancelled, run_id, shut_down_host, cancellable, cancel_requested, started_utc, ended_utc, steps: [{ id, state, detail }] }`; the finished action stays readable until the next start. `POST /end-night/cancel` stops at the next step boundary (the warm-up checks between ramp steps) and leaves the rig as it is; it never takes effect once the poweroff has started, and then `cancellable` is false. It answers 200 with the status whether or not it took effect. `end_night.progress` carries `{ run_id, state, step, step_state, detail, cancellable }`: `step` and `step_state` are null for a change of the action itself (started, cancel requested, finished). A `POST` while one runs is a 409 with `reason: end-night-in-progress`.

**Reasoning:** the unattended shutdown already parks, warms and disconnects in the right order; End Night shares those steps (`ShutdownLadder`) and adds the run abort, Find Home and the host poweroff around them. The poweroff is the one step that cannot be undone and the Pi then cannot report back, so it is gated on the mount being safe, and a cancel cannot race it. The poweroff goes through the root-owned helper unit of ADR 0017; the daemon only asks systemd to start it.

**Spec ref:** #1901; `Services/EndNightService.cs`, `Services/ShutdownLadder.cs`, `Endpoints/EndNightEndpoints.cs`, `Contracts/EndNightDtos.cs`, `Contracts/WsEvents/EndNightPayloads.cs`, `Services/HostPoweroffStarter.cs`. Tests `EndNightServiceTest`.

**Related:** #1901, ADR 0009, ADR 0014, ADR 0017, ADR 0022, ADR 0023

## 2026-11-19 — Polar Align measures with motor moves and three solves, NINA's way (10° steps)


*(Superseded in part by the 2026-11-24 "Done chains" entry at the end of this log: `check_step_deg` is removed; the verify measurement turns by `seed_rotation_deg`.)*
*(Superseded in part by the 2026-11-24 "timed RA turns" entry at the end of this log: a turn is timed, not stopped on the mount's reading, and the fit is cross-checked against the turn the motor was told.)*

**Endpoint(s) or area:** `GET`/`PUT /api/v1/profile/polar-align` (`seed_rotation_deg` default 60 → 10, clamp 5–120 → 5–30; `check_step_deg` default 30 → 10, clamp 5–60 → 5–30); the routine's mount moves; `polar_align.error` reason `slew_failed` now also covers a refused, stalled or slow motor move.

**Decision:** *(Superseded in part by the 2026-11-21 #2081 entry below: a motor that runs the wrong way is no longer reversed; it stops and the run fails as `turn_wrong_way`.)* every stage measures the axis like NINA's Three Point Polar Alignment: three solves with two RA turns of `seed_rotation_deg` between them, and the axis is the circle through the three pointings (`FitAxisThreePoint`, each solve moved to the last one's time by the Earth's turn) — the two-point seed and its reliance on the mount's reported turn are gone; the reported turns only cross-check the fit (over 5° of mismatch, or a cone under 1°, is `axis_fit_failed`). No polar-align move is a GoTo any more: the tilt off the axis from Home (5° of Dec) runs the Dec motor and each turn runs the RA motor (`MoveAxis` through the telescope service's leased call, 3 s lease), at 3°/s and 1°/s for the last 3°, stopping on the mount's position read from the driver four times a second; a motor that runs the wrong way is reversed once; a move with no progress for 10 s, or over three times its slow travel time, stops and fails as `slew_failed`; Stop and every failure stop the motor. The return to the start pointing with `use_home: false` is still a GoTo.

**Reasoning:** 2026-11-18 on the HAE29C: the GoTo from Home to Dec 85° left the firmware to choose a pier side, and at Home (hour angle ±6 h) it chose the flipped one and swung the tube toward the pier; the 60° seed turn had already been reported as alarming. A motor move cannot change the pier side, and 10° steps keep the whole measurement within 20° of Home. Rig check the same night: rough, fine and Verify ran with motor moves only; Verify read 0.79′ against the fine stage's 0.18′ (0.62′ apart), turn mismatch 0.05°.

**Spec ref:** `Services/PolarAlignService.Stages.cs` (`MoveAxisUntilAsync`, `FitThreePointOrFail`), `Services/PolarAlignSettingsClamp.cs`, `Services/TelescopeService.cs` (`ReadPointingNowAsync`), `Contracts/ProfileDtos.cs`.

**Related:** #2048, #1591, #1735

## 2026-11-19 — Polar Align: Stop really stops (`stop_tracking_when_done`, `mount_did_not_stop`) (#2048)


*(Superseded in part by the 2026-11-24 "Done chains" entry at the end of this log: `stop_tracking_when_done` is removed (every run ends with tracking off); Done no longer ends the run but chains into Home, verify, Home; a reading counts toward the stop's confirmation by when the mount sampled it, not by its age. Stop, the sequence start and `mount_did_not_stop` stand.)*
*(Superseded in part by the 2026-12-15 entry "Polar Align waits to see the mount stand still after a turn" (#2067): the run's exit sends its stop again while the mount took none, still moves or cannot be seen, and confirms it for 20 s after the first round, not 8 s; `stop` answers after 70 s at most, not 47.25 s, and the app waits 80 s.)*
**Endpoint(s) or area:** `POST /api/v1/equipment/polaralign/stop`, `…/complete` and the sequence start that ends an open routine; `GET`/`PUT /api/v1/profile/polar-align` gains `stop_tracking_when_done` (default true); `polar_align.error` gains the reason `mount_did_not_stop`; the telescope service's `slew_aborted` event carries `reason: "polar_align"` for the routine's own aborts.

**Decision:** every end of a run stops the mount, as NINA's Three Point Polar Alignment does (the catch around its RA move sends MoveAxis 0, its finally turns tracking off when StopTrackingWhenDone). Stop, Done and a sequence start first fence the run and send AbortSlew (when a GoTo, Find Home or motor move of the routine may run, or the mount reads as slewing), then MoveAxis 0 on the primary and the secondary axis, before they wait on any lock or on the run; the request's token never cancels it. The run's own exit — after a Stop, a failure, an exception, a time bound, the check's verdict or daemon shutdown — sends the same round again and confirms it: two fresh reads at least 1.5 s apart, at least 2 s after the last command, both not slewing and under 0.05° apart in RA and in Dec; the round is resent at +2 s and +4 s, and the confirmation gives up after 8 s. Then tracking: with `stop_tracking_when_done` on (the default) it is turned off; off, a run that finished (Done, or the check's verdict) gives back the tracking it found, unless another caller wrote tracking since the run's last write; a Stop, a sequence start, a failure or a shutdown always leaves tracking off. Guiding that takes the guide camera from an open run (custody, ADR 0016) ends it like a Stop but hands back the tracking the run found, whatever the setting: guiding needs tracking, and unlike a GoTo it does not turn it on. A failure is reported after the stop, with "Ara could not confirm that the mount stopped. Cut the mount's power now, …" appended when the stop was not confirmed. A Stop whose stop was not confirmed ends in `failed` with `polar_align.error` `mount_did_not_stop`, never `stopped`. The hand-back (Done with the setting off, or Guiding) applies only to a mount whose stop was confirmed; otherwise tracking goes off. A Stop whose run does not unwind within its grace (stuck in a call that ignores cancellation) confirms the stop itself and turns tracking off at once. An end request (Stop, Done, a sequence start, shutdown) that lands while a `start` still holds the routine's lock (taking the guide camera, stopping the guider's loop) means that `start` launches no run: it answers 409 "polar alignment was stopped while it was starting" and gives the camera back. A motorised unpark is fenced and aborted like the other motion. `stop` and `complete` therefore answer once the stop is confirmed (2 s at least, 47.25 s at most for a stuck run: the daemon's `EndWorstCase`); the app waits up to 60 s for them, which a test checks against that bound.

**Reasoning:** on RC51 (iOptron HAE29C on AlpacaBridge) PA's Stop only cancelled the routine: a Find Home or GoTo under way kept moving, a motor move stopped only in the run's `finally` (or when its lease ran out), and the exit turned tracking back on (the incident log shows `:Q#` then `:ST1#`). A Stop that waited on `_opLock` with the request's token never reached the mount at all once the client gave up.

**Spec ref:** `Services/PolarAlignService.MountStop.cs`, `Services/PolarAlignService.cs` (`EndRoutineAsync`, `RunRoutineAsync`, `FailRoutineAsync`, `Dispose`), `Services/PolarAlignService.Stages.cs` (`BeginMotion` before each Find Home, GoTo and motor move), `Services/TelescopeService.cs` (`AbortSlewAsync(reason)`, `ReadSlewingNowAsync`), `Contracts/ProfileDtos.cs`. NINA: `PolarAlignment/Instructions/PolarAlignment.cs` 791-805 and 1037-1041. Tests `PolarAlignServiceTest.Stop.cs`.

**Related:** #2048

## 2026-11-19 — `CameraStateDto.cooler_not_responding` (#2076)

**Superseded in part on 2026-12-21** (`cooler_stopped`): the daemon does send the cooler write again, and a dead cooler pauses the run.

**Endpoint(s) or area:** `GET /api/v1/equipment/camera` (`runtime`): `CameraStateDto` gains the optional `cooler_not_responding` (bool, default false).

**Decision:** true while a cooler that Ara switched on does not respond. That is: `CoolerOn` has read back off for 1 min without a break, or it reads on at ≤ 1 % power with the sensor more than 2 °C above the set-point and not closing on it for 1 min. An unknown `CoolerOn` read neither sets nor clears it. It clears when the cooler responds, when the cooler is switched off, and on a reconnect. Only Ara's own cooler-on arms it; a cooler that another client or the driver's session restore switched on is not watched. When it is set, the daemon publishes one `value_mismatch` camera fault (notify-only Warning: no retry, pause or escalation) whose details start "Cooler not responding: is the camera's 12 V connected?". The daemon never re-sends the cooler write. A sequencer Cool Camera step whose cooler reads off for 1 min (in the ramp or the wait) fails through the normal step failure with the same hint, instead of after the 10-min regulating bound.

**Reasoning:** 2026-11-19: the Uranus-C Pro had no 12 V. The driver accepted `CoolerOn = true` and read it back false at 0 % power for hours, and nothing told the user. The drift monitor (§42.2) disarms while `CoolerOn` reads off, so it could not see this.

**Spec ref:** `Services/CoolerResponseWatch.cs`, `Services/CameraService.cs` (`ReadTick`, `SetCoolerAsync`), `Services/CameraService.Sequencer.cs` (`RegulateTemperatureAsync`), `Contracts/EquipmentDtos.cs`; client `models/camera_status.dart`, `screens/simple/simple_shell.dart`.

**Related:** #2076, #1076, #1210

---

## 2026-11-20 — #2073 `POST /equipment/telescope/slew` turns tracking on first and refuses a counterweight-up target: `counterweight-limit` (ADR 0022)

**Endpoint(s) or area:** `POST /api/v1/equipment/telescope/slew`; the `RefusalReason` schema in `openapi.yaml`.

**Decision:** the daemon turns the mount's tracking on (when it reads off) right before it sends the GoTo, as the sequence GoTo and Park already do; the answer stays 202, and a GoTo the mount then refuses is logged with the driver's reason in the message. A slew (not a sync) to a target below the pole within 2 h of the lower meridian (|hour angle| > 10 h, which is a counterweight angle over #2048's 60° default by the shared model φ = 90° − the distance from the hour angle to the nearer of 0 h and 12 h) answers 409 `application/problem+json` with `reason` `counterweight-limit` and the extensions `hour_angle_hours`, `counterweight_angle_deg` and `limit_deg`, and dispatches nothing. The check runs only on a German equatorial mount: the daemon reads ASCOM `AlignmentMode` once per connect, skips the check for `algAltAz` and `algPolar` (fork), and checks a mount that does not answer (logged once). The horizon check runs first. `force` does not bypass it. A profile with no site lets the slew through. The limit is a constant until #2048 adds its setting. The twelfth cause of the `RefusalReason` enum (after `mount-position-unverified`).

**Reasoning:** on 2026-11-19 four GoTos from the Mount panel were refused by the mount ("SlewToCoordinatesAsync requires Tracking to be true") and Ara showed no reason. Two of them were at hour angle ≈ −11.1 h, counterweight-up on the HAE29C, and only the tracking refusal stopped them. Turning tracking on removes that accidental barrier, so the counterweight check ships with it. Above the pole a target near the meridian also has φ near 90°, but that is the normal meridian-flip zone, so only targets below the pole are checked.

**Spec ref:** `Services/CounterweightGuard.cs`, `Services/TelescopeService.cs` (`SlewInBackground`), `Services/MoveAdmission.cs` (`LimitRefusal`), `Services/TelescopeService.cs` (`SlewAdmittedAsync`; #2139), `Contracts/Refusals/RefusalCatalog.cs`. Tests `GotoCounterweightRefusalTest`, `TelescopeRestGotoTrackingTest`, `RefusalHandlerTest`; client `lib/services/refusal.dart`.

**Related:** #2073, #2048, #2070, ADR 0022

---

## 2026-11-20 — #2044 meridian timing on the wire, and a stop before the meridian with the flip off: `telescope.limit_reached`

**Endpoint(s) or area:** profile JSON `safety` (`SafetyPoliciesDto`): `minutes_after_meridian` (int, default 5), `max_minutes_after_meridian` (int, default 10), `stop_before_meridian_min` (int, nullable, default null). WebSocket `telescope.limit_reached` (typed payload `TelescopeLimitReachedPayload`: `limit`, `minutes`, `tracking_stopped`, `runs_paused`, `detail`).

**Decision:** `minutes_after_meridian` and `max_minutes_after_meridian` are NINA's `MinutesAfterMeridian` and `MaxMinutesAfterMeridian`, applied to the flip settings with the existing `meridian_pause_min` (negative values read as 0; minutes-after is clamped to the max). The defaults are NINA's, so an older profile flips as before. A non-zero `meridian_pause_min` still overrides both (a hard stop before the meridian). Simple Mode's "At the meridian" writes one signed value onto the three: N min before → pause N, after 0, max 5; on it → all 0 but max 5; N min after → pause 0, after N, max N + 5. (Since the 2026-12-04 entry the pause is never 0: Simple Mode picks it on its own row, and "At the meridian" writes only after N, max N + 5.) `stop_before_meridian_min` is read only with `meridian_flip_auto` false: the daemon's `MeridianStopWatch` (15 s tick) stops tracking and guiding and pauses the active runs once when the mount tracks and its pointing is that many minutes or less before the upper meridian, then publishes `telescope.limit_reached` with `limit` `stop_before_meridian`. It runs with or without a plan (`runs_paused` 0), never slews or parks, re-arms when the pointing leaves the window, and does nothing with the flip on, with null or 0, with no site or with no position. `tracking_stopped` is false when the mount did not take the command; the watch then sends the stop again each tick, with no second event.

**Reasoning:** with the flip off nothing but the mount's own firmware stopped a mount tracking into the pier; the flip trigger is inert with AutoFlip off. The two flip-window values existed in the daemon but not on the wire, so the client could not set when a flip runs after the meridian.

**Spec ref:** `Contracts/ProfileDtos.cs`, `Services/StoreBackedProfileService.cs` (`ApplyMeridian`), `Services/MeridianStopWatch.cs`, `Contracts/WsEvents/TelescopePayloads.cs`. Tests `MeridianStopWatchTest`, `StoreBackedProfileServiceMeridianTest`; client `state/settings/safety_policies_state.dart`, `screens/simple/simple_mount_limits.dart`.

**Related:** #2044, #1589, ADR 0014

---

## 2026-11-20 — Polar Align starts like NINA: no Home, no GoTo, a confirm step, parked refused; `use_home` retired (#2048)


*(Superseded in part by the 2026-11-24 "Done chains" entry at the end of this log: after Done the routine sends the mount Home itself, with the mount's own Find Home, before and after the verify measurement. It still sends no GoTo and never unparks.)*
*(Superseded in part by the 2026-11-24 "timed RA turns" entry at the end of this log: the confirm step, `GET /polaralign/start-plan`, the start body's `confirmed`, `direction` and `new_origin`, and `polar-align-unconfirmed` are removed; a start is from the mount's Home position (`polar-align-not-home`). The parked refusal and the retired `use_home` stand.)*

**Endpoint(s) or area:** new `GET /api/v1/equipment/polaralign/start-plan?stage=` → `PolarAlignStartPlanDto { stage, direction: east|west, step_deg, turns, max_sweep_deg }`; `POST /api/v1/equipment/polaralign/start` body `PolarAlignStartRequestDto` gains `confirmed` (default false) and `direction`; two Refusal causes, `polar-align-mount-parked` (409) and `polar-align-unconfirmed` (409, with `direction`); `GET`/`PUT /api/v1/profile/polar-align` loses `use_home`; `polar_align.needs_home` is retired from the event catalog, the `homing` state is no longer published, and `waiting_for_home` is always false.

**Decision:** *(Superseded in part by the 2026-11-21 #2081 entry below: the first turn's direction is `polar_align.east_direction`, not away from the meridian.)* the routine starts from where the user pointed the mount, as NINA's Three Point Polar Alignment started from the current position. No stage calls Find Home, no stage slews (the `use_home: false` return GoTo is gone), and the routine never unparks: a parked mount is the `polar-align-mount-parked` Refusal at `start-plan` and at `start`, before the camera is taken or anything moves. `start` moves the mount only with `confirmed: true` and the `direction` the user was shown; otherwise, or when the direction read from the mount now differs (the hour angle crossed the meridian since), it is the `polar-align-unconfirmed` Refusal, carrying the direction the run would turn now. The first turn's direction is unchanged (away from the meridian, read once at `start`). With no Home between the stages, each later stage keeps its turns inside the band the user confirmed (`max_sweep_deg` = 2 × the larger of `seed_rotation_deg` and `check_step_deg`, or 2 × `check_step_deg` for a check-only start): it turns back over the arc when it then ends no more than 2° past the start, away when it then ends inside the band, and otherwise first turns back to the start with the RA motor; the offset is the hour-angle change since the start. `started` opens in `seeding` (coarse, fine) or `checking` (check). A stored or PUT `use_home` is an unknown member and is ignored.

**Reasoning:** RC51 went into the pier after Find Home: AlpacaBridge answers "at Home" from a fresh status read, and the routine took that as proof of where the mount was. NINA never homes or parks (PolarAlignment.cs 165-169, 510-526) and refuses a parked mount (1108-1110). Ara starts from the user's pose instead of NINA's alt/az GoTo, so the user must see where the RA axis will turn before it does; that GoTo waits for the mount-clock check (#2071), AlpacaBridge #2395 and a pier-side read after the slew.

**Spec ref:** `Services/PolarAlignService.cs` (`MountPreflight`, `PlanStartAsync`, `GetStartPlanAsync`, `StartAsync`), `Services/PolarAlignService.Stages.cs` (`PlanStageTurns`, `TurnDirectionForStageAsync`), `Contracts/Refusals/RefusalCatalog.cs`, `Endpoints/EquipmentEndpoints.cs`; client `lib/widgets/imaging/polar_start_confirm.dart`. Tests `PolarAlignServiceTest.Start.cs`.

**Related:** #2048, #2071, #2073, ADR 0022

## 2026-11-20 — Polar Align bounds the RA sweep across runs from a session origin (#2089)

*(Removed: see the 2026-11-24 "timed RA turns" entry at the end of this log. Nothing in this entry is live.)*

**Endpoint(s) or area:** `PolarAlignStartPlanDto` gains `new_origin` (bool), `origin_offset_deg` (signed, + east) and `sweep_limit_deg`; `PolarAlignStartRequestDto` gains `new_origin` (default false), which must equal the plan's (else `polar-align-unconfirmed`); new Refusal cause `polar-align-sweep-limit` (409, with `offset_deg` and `limit_deg`) at `start-plan` and `start`.

**Decision:** *(Superseded in part by the 2026-11-20 #2066 fresh-reads entry below: a failed driver read is now `pointing_unknown`, not `mount_fault`; and by the 2026-11-21 #2081 entry: the direction at a new origin is `polar_align.east_direction`.)* with no Home between runs, each Start built its band from wherever the mount was, so "Adjust again" after Verify turned 20 → 40° from the first start. The daemon keeps a sweep origin per mount session: the pose of the first confirmed start after the mount connects. A later start reads its offset from the origin and turns back toward it (within 2° of it, the origin's first direction); a start whose turns would take the RA axis more than 30° from the origin (`MaxSweepFromOriginDeg`; a run whose own band is wider keeps to its band plus 2°) is refused. Only RA differences the mount reports are used, less the Earth's turn over the daemon's monotonic clock — never the mount clock, LST or absolute RA (#2071, #2070). The origin is forgotten when the mount session changes (`ITelescopeService.SessionEpoch`: connect, disconnect, trip), on a daemon restart (it lives in memory), and when the mount moved more than 1° from where Polar Align's own moves last left it beyond what tracking explains (the smaller of the reading's change, still while tracking, and the mechanical turn, still while not: `MovedByOtherMeansDegBetween`), or its pier side changed: the plan then says `new_origin: true`, and the start must carry it, so the user confirms the pose as a new start. The direction at a new origin is unchanged (away from the meridian). Tracking that stays on, or stays off, between runs is not a move by other means (a run that hands tracking back would otherwise lose its origin within minutes and the next run would walk on); tracking switched on or off between runs can read as one, since neither the reading nor the axis then stands still, and the next start is a new origin the user confirms. The offset from the origin still counts the tracking turn, so a start after long tracking may be refused until the mount is slewed back. The confirm step says a continued start's turns go back toward the origin only when they do: within 2° of it they turn the origin's first way. Every reading of a motor move comes from the driver; a failed one stops the motor and fails the run (`mount_fault`), since progress read from the cached (0, 0) placeholder could reverse the motor away from the origin.

**Reasoning:** reviewers of #2089 found the cross-run walk toward the pier. Differences of the mount's own readings hold even when its clock or zero is wrong; the confirm step keeps the user in the loop whenever the origin is reset.

**Spec ref:** `Services/PolarAlignService.SweepOrigin.cs` (`PlanSweep`, `MovedSince`, `MechanicalTurnDeg`), `Services/PolarAlignService.cs` (`PlanStartAsync`, `StartAsync`), `Services/TelescopeService.cs` (`SessionEpoch`); client `lib/widgets/imaging/polar_start_confirm.dart`. Tests `PolarAlignServiceTest.Sweep.cs`.

**Related:** #2048, #2089, #2070, #2071, ADR 0022

## 2026-11-20 — Emergency Stop latches first; any stop from outside ends Polar Align; `polar-align-moving-mount` (#2066, #2067)

**Endpoint(s) or area:** new Refusal cause `polar-align-moving-mount` (409, no parameters) at `POST /equipment/telescope/slew` (not a sync), `/moveaxis` (a non-zero rate), `/home` and `/park`; new `polar_align.error` reason `slew_aborted_externally` (replaces `slew_failed` for a stop from outside); `POST /server/emergency-stop` gains a step 0. Server-internal: `ITelescopeService.FenceMotion(reason)` and `AbortReasonSince(epoch, except)`; `IPolarAlignService.StopForTakeoverAsync(by)` and `IsMovingMount`.

**Decision:** Emergency Stop's first step, before its event and every rung, counts the stop in the mount's `AbortEpoch` with no command to the mount, so a polar alignment between two turns cannot start the next one, or turn tracking on, while a slow rung (the dome, the run abort) holds the ladder. A REST Park and Find Home count as a stop too; a REST GoTo accepted just before a Park, whose move has not gone out yet, is then dropped (the park wins), as one accepted before a Stop Mount already was. A Find Home reads the count at its request, as a Park and a GoTo do, and is dropped (its 202 stands) when a stop lands before the homing goes out. Polar Align reads `AbortEpoch` once, when Start is called (it read it afresh at each motor move, so a Stop Mount during a solve became the next turn's baseline and the turn started after it), and checks it before every motor move, Polar Aligner move and tracking switch-on, after every seed frame and each live frame, between the stages and on every poll of a move. A count it did not raise (its own AbortSlew sends are counted) fails the run with `slew_aborted_externally`, worded by what raised it: Stop Mount (`user_request`), Emergency Stop, the meridian-flip watchdog, a park or a Find Home. After Stop Mount or the watchdog the run's exit stops the mount and confirms it, as on any end. After Emergency Stop, a park or a Find Home the mount is the sender's: the exit sends no stop of its own (an AbortSlew would abort the park) and writes no tracking. Emergency Stop's Polar Align rung, the safety park and the equipment-fault park end a running polar alignment with `StopForTakeoverAsync`: the run's first stop round goes out before any wait, as for Stop, but no confirmation follows (up to 8 s, which held the rung past its 10 s bound and reported it as failed); Emergency Stop then stops the mount and the Polar Aligner again, and the two parks stop the Polar Aligner and then park, each step bounded at 10 s. A leased motor renewal is checked against its abort count before the renewal itself, so a stop that cancels no lease (the latch) is never outlived by a renewal that only extends one; the refused lease runs out and stops the axis. While a live run's motor move is under way, or its stop is not confirmed yet, the telescope endpoints answer a GoTo, a pad move, Home or Park with `polar-align-moving-mount`; a sync, a pad stop and Stop Mount always go through, and a run that ended with its stop unconfirmed no longer blocks them. `openapi.yaml` now declares what `/park`, `/home` and `/moveaxis` answer: 202 (they were listed as 200), and 409 problem (the Refusals above, and the pad's not-connected or unusable-rate 409); `/moveaxis` also its 400.

**Reasoning:** the review of the Polar Align motion-safety cluster (#2048 ARA-2, #2066, #2067) found the one window left where Polar Align could start motion after a stop: the per-move abort reading, Emergency Stop latching only at its first AbortSlew (after up to two 10 s rungs), and the safety park parking around a running routine. Stop still answers after its unwind (no immediate 202), as #2086 chose.

**Spec ref:** `Services/EmergencyStopService.cs` (`FenceMountQuietly`), `Services/TelescopeService.cs` (`FenceMotion`, `AbortReasonSince`, `BumpAbortEpochUnlessAbortedSince`, `MoveAxisAsync`), `Services/PolarAlignService.MountStop.cs` (`ThrowIfStoppedFromOutside`, `StopForTakeoverAsync`, `IsMovingMount`), `Services/SafetyReactionService.cs` and `Services/FaultReactionService.cs` (`StopPolarAlignQuietlyAsync`), `Services/PolarAlignService.Aligner.cs` (`CorrectOnceAsync`), `Services/MoveAdmission.cs` (`ThrowIfPolarAlignMovesTheMount`), `Services/TelescopeService.cs` (`ThrowUnlessPersonAdmitted`; #2139). Tests `PolarAlignServiceTest.ExternalStop.cs`, `EmergencyStopServiceTest`, `SafetyReactionServiceTest`, `FaultReactionServiceTest`, `TelescopeMoveAxisLeaseTest`, `TelescopeRestGotoTrackingTest`, `EquipmentEndpointsSlewTest`, `EquipmentEndpointsMoveAxisTest`.

**Related:** #2048, #2066, #2067, #2086, #2089, ADR 0022

## 2026-11-20 — Guider fault details `dec_runaway` (#1589)

**Endpoint(s) or area:** WebSocket event `equipment.fault` (`device_type: "guider"`).

**Decision:** a fourth guider `details` value, `dec_runaway`, with `kind` `tracking_lost`. The daemon publishes it when the Dec error grows for 10 guide frames in a row with the Dec pulses at their maximum, and stops guiding. The reaction is the existing guider one (`on_guider_lost`), and its `recovered` comes once guiding is started again and has settled. No new field, event or kind.

**Reasoning:** `details` is free text that the client shows but does not map, so an added value needs no client change.

**Spec ref:** `Services/GuiderService.DecRunaway.cs`, `Services/GuideAxisRunaway.cs`, `Services/FaultReactionService.cs` (`RunGuiderEpisodeAsync`). Tests `GuiderDecRunawayTest`, `GuideAxisRunawayTest`.

**Related:** #1589, #1588, #1716

## 2026-11-20 — The Polar Aligner's Stop is verified; each move is followed; a run's travel and moves are capped (#2069, #2102)

**Endpoint(s) or area:** `polar_align.correction` and the status's `correction`: new `cause` values `stop_not_confirmed`, `stop_confirmed`, `travel_limit` (with `axis`) and `move_limit`; `wrong_direction` and `wrong_scale` can now come from any move, not only the test move. `POST /api/v1/equipment/polaraligner/stop` answers 409 (Problem, detail starting `stop_not_confirmed`) when the device does not confirm the Stop; `POST /api/v1/equipment/polaraligner/home` answers 409 while a Stop is owed; `POST /api/v1/equipment/polaralign/correction/resume` answers 409 while a Stop is owed (`openapi.yaml` now lists its 202 and 409, and `…/correction/stop`'s, which it showed as 200). `polar_align.error` gains the reason `aligner_did_not_stop`. Server-internal: `PolarAlignerVerifiedStop`, `IPolarAlignerSource.StopOwed` / `NoteStopOutcome`.

**Decision:** every Stop of the Polar Aligner is verified, as the mount's is (#2048 ARA-19): Stop goes out, then Status is polled until neither axis reports moving, for up to 3 s, with Stop sent again evenly over that window, three times in all. Only a still reading after a Stop the device answered confirms it: a Stop it accepted, or one it refused with its own error (a driver without Stop; the link works), never one that did not get through. This holds for the correction Stop, the routine's own stops, every end of a run (Stop, Done, a failure; it runs beside the mount's exit stop, not before it), the Stop route, Emergency Stop's two aligner rungs and the safety and fault parks (which reach the device through the Stop route). Not confirmed: the stop is owed. The run's state says `stop_not_confirmed` (a lost link keeps `link_lost`, whose sentence already says so), the Stop is sent again at each measurement and at the end of the run (a Stop owed from before the run too, so a check whose end cannot confirm it ends `failed`, not `checked`), nothing moves and Resume and Home are refused until one is confirmed; the Stop route answers 409, so Emergency Stop reports `stop_polar_aligner` among its failed rungs. A Stop owed from before a run (the Stop route, Emergency Stop, an earlier run's end) that the run's first resend does not confirm stops that run's correction with `stop_not_confirmed`; once a later resend confirms it, the state turns to `stop_confirmed` and the run sends no move until the person's Resume, which drives the device again from a new device read and test move (the run never starts moving a device that would not stop by itself). The app offers Home and Resume for `stop_confirmed`. A run's end (Stop, Done, a failure, the check's verdict) that cannot confirm the Polar Aligner stopped ends `failed` with `polar_align.error` `aligner_did_not_stop` ("Ara could not confirm that the Polar Aligner stopped. Cut the Polar Aligner's power if it still moves; …"), never `stopped`; a failure keeps its own reason and gains that sentence, and `mount_did_not_stop` wins when the mount did not stop either. The app offers Stop in place of Resume while the state says `stop_not_confirmed`; that Stop (`POST …/polaralign/correction/stop`, also Emergency Stop's routine rung) goes to the device that answers now, as the run's own resend does (the run may not have read the device yet, or the link was lost and reconnected), and when it confirms a Stop that stopped the run with `stop_not_confirmed`, the state turns to `stop_confirmed` and waits for Resume. A run that outlives the stop path's 15 s unwind grace and only then finds its Polar Aligner stop unconfirmed still has `aligner_did_not_stop` told, once, after `polar_align.stopped`. An owed Stop belongs to the device it was sent to (its carrier and UniqueId): the same device on a new connection still owes it, while a different Polar Aligner that connects in its place does not, and the old one owes it again if it comes back. A run with no Polar Aligner connected is not affected by a Stop an absent device owes: there is nothing to stop and nothing that can move, so the run neither stops its correction with `stop_not_confirmed` nor ends `failed` with `aligner_did_not_stop` for it, and `home` answers 409 `no Polar Aligner is connected`. A device call that fails in any way during a verified stop is no answer: the stop is not confirmed and stays owed. The 3 s window bounds the whole verified stop on a slow link too: no Stop or Status call starts after it, and a call still waiting at its end counts as no answer (`stop_not_confirmed`), so Emergency Stop's aligner rung (two verified stops) stays well inside its 10 s bound. When the device reports `position` (PositionArcmin), each finished move must change it by 0.5× to 2× the amount sent, with its sign (0.2× for an axis's first move, and for its first move after it reverses direction, on a device without `backlashHandled`; one step of the device's resolution either side), else the motors stop with `wrong_direction` or `wrong_scale` before the next move. A run keeps each axis's net travel (the signed sum of the moves sent) within max(3 × that axis's offset at the run's first measurement + 30′, 10′), and sends at most 40 moves; a plan that would pass either is not sent, and the motors stop with `travel_limit` or `move_limit`. A device whose `canStop` is false is sent at most 10′ per move. The caps hold across a Resume. The aligner's own `mount_tracking` check stays as a second guard behind the live readout's tracking check.

**Reasoning:** the Polar Aligner moves the mount's polar axis, so it is held to the rule the mount is held to: a stop is confirmed or reported as owed, each move goes the way and the distance sent, and a run cannot push an axis or send moves without bound. The device's own range is not in its `Info`, so the travel cap is not bounded by it yet.

**Spec ref:** `Services/PolarAligner.cs` (`PolarAlignerVerifiedStop`, `IPolarAlignerSource`), `Services/PolarAlignerService.cs` (`StopAsync`, `HomeAsync`), `Services/PolarAlignService.Aligner.cs` (`StopDeviceVerifiedAsync`, `ReportStopAsync`, `CheckRunBounds`, `CheckFollowed`, `AlignerTravelCap`, `EndAlignerRunAsync`, `NoteAlignerEndAsync`, `AlignerDidNotStop`), `Services/PolarAlignService.cs` (`RunRoutineAsync`, `FailRoutineAsync`, `EndRoutineAsync`), `Endpoints/EquipmentEndpoints.cs` (the correction routes' metadata); client `lib/widgets/imaging/polar_aligner_block.dart`. Tests `PolarAlignServiceTest.Aligner.cs`, `PolarAlignerServiceTest`.

**Related:** #2048, #2069, #2102, #1971

## 2026-11-20 — A daemon write of a client section publishes `profile.updated`; the first-flip re-arm answers an `ETag` (#1807)

**Endpoint(s) or area:** WebSocket `profile.updated { section }`; `POST /api/v1/profile/safety/first-flip/rearm`.

**Decision:** when the daemon changes a section a client can load (one of the routes that answer an `ETag`) outside the profile routes, it publishes the same `profile.updated { section }` with the route name a route write uses ("site", "optics", "safety", "phd2", "guider-advanced", "camera-electronics", "filter-wheel", "dome", "storage", ...). One listener on the store's change event compares each section's `ETag` with the last one it saw and publishes each section whose tag moved, once, whoever wrote it: time sync's location, plate solve's learned focal length, the camera and mount connect-time fills, the flip executor's first-flip confirmation (since the 2026-11-20 #1589 entry below, its completed-flip record; the user's confirm is a route write), the auto-flats capture choice, the guider's camera reconcile and guiding assistant, the dome follower, the filter-wheel label mirror, storage configure. A route write still publishes once: the route announces its own section while it runs, so the listener skips it; a second section the route write changes too (a real optics change clears `first_flip_confirmed`) is published as well. A whole-profile apply (select, the delete fallback, the boot load) publishes nothing, as before. A section with no client route (calibration records, the identity record) publishes nothing. The first-flip re-arm carries the safety section's metadata, so its 200 answers the stored safety section's `ETag`; it still takes no `If-Match`.

**Reasoning:** a daemon write moved the tag with no event, so a client holding the section kept the old tag and its next Save was a 412 that said the settings changed on the rig (after a time sync, a plate solve, a flip, a guiding assistant run). One listener on the store covers every writer, present and future, instead of a call at each.

**Spec ref:** `Services/ProfileSectionChangePublisher.cs` (`ProfileSectionChangePublisher`, `ProfileWriteScope`), `Endpoints/ProfileEndpoints.cs` (`PublishUpdatedAfterWrite`, `PublishDaemonProfileWrites`, `SectionRoutes`), `Services/ProfileStoreSnapshot.cs` (`Apply`), `Program.cs`.

**Related:** #1807, #1644; ADR 0015; tests `DaemonProfileWriteEventTest`, `PreferenceSyncWiringTest`.

## 2026-11-20 — Polar Align stop contract: a lost mount gets its stop on reconnect, a pad stop ends the run, a takeover fences the run (#2066)

*(Superseded in part by the 2026-12-15 entry "Polar Align waits to see the mount stand still after a turn" (#2067): the run's exit sends its stop again while the mount took none, still moves or cannot be seen, and confirms it for 20 s after the first round, not 8 s; the 8 s are now only the wait for a mount that is not connected.)*

**Endpoint(s) or area:** `POST /equipment/telescope/moveaxis` with rate 0 while Polar Align turns the mount now also counts a stop in `AbortEpoch` with the reason `pad_stop` (still 202); `polar_align.error` `slew_aborted_externally` gains the pad's wording; `POST /server/emergency-stop`'s `stop_polar_align` step answers within 9 s. Server-internal: `IPolarAlignService.StopForTakeoverAsync` is bounded (`TakeoverStopBound`, 9 s); a REST GoTo whose PUT returns after a stop landed is aborted again.

**Decision:** the abort contract of #2048 had five holes left after #2097. A stop to a mount that is not connected gave up at once with `mount_did_not_stop`; a round that cannot reach the mount is now not a send, and it is tried again on every poll until the client reconnects, inside the same 8 s window. Polar Align counted any move of the stop count during its own AbortSlew as its own, so a Stop Mount that landed while that send was refused (not connected) was hidden from the run-wide watch and from the next Start's baseline; it now counts only the counts the telescope service tagged `polar_align`. A takeover (Emergency Stop's rung, the safety and fault parks) waited for the routine without bound inside the caller's 10 s, and a stuck run, or an earlier Stop still confirming its stop, then sent its stop round after the park had started and aborted it; past 9 s the takeover now fences the run (no stop of it goes out any more) and answers, and an end that abandons a run stuck past its 15 s grace fences it the same way. A pad stop during a turn stopped the axis without a count, and the routine's next lease renewal started the motor again; it is now counted first, the renewal is refused and the run ends with `slew_aborted_externally`. A REST GoTo whose PUT was still on the wire when Emergency Stop latched (or Stop Mount aborted) could reach the mount after the stop; it is aborted again under the stop's reason, unless the latest count since its reading is a park or Find Home (that move goes on; one that a later stop stopped does not count), or a GoTo, park or Find Home (REST, sequencer or mediator) was sent after that latest stop: the newer move goes on. A REST command counts as sent after the stop only when its own request's reading is (an older one is dropped by the stop anyway), from its request on (it may still be waiting for the guider); a sequencer or mediator one, by the count when it is noted, before its pose check. A newer command whose call has not returned yet holds the second abort back: the abort goes out if that command is refused or dropped and no other as new is left, and is dropped once one reaches the mount or another AbortSlew goes out.

**Reasoning:** the stop-contract PR of the #2048 plan (PR 1), from the #2066 acceptance and ADR draft rule 3 (`Abort_racing_a_delayed_slew_PUT_aborts_again`). The 9 s bound keeps the fence up before every caller's 10 s bound runs out, so Emergency Stop's `stop_polar_align` step is no longer reported as failed on a stuck run.

**Spec ref:** `Services/PolarAlignService.MountStop.cs` (`StopMountMotionAsync`, `SendMountStopAsync`, `CountOwnAborts`, `StopForTakeoverAsync`, `FenceStops`, `PadStop`), `Services/PolarAlignService.cs` (`EndRoutineAsync`, `RunRoutineAsync`'s exit), `Endpoints/EquipmentEndpoints.cs` (`MoveAxisAsync`), `Services/TelescopeService.cs` (`SlewInBackgroundAsync`, `NoteMotionDispatched`, `NoteMotionRequested`, `NoteMotionSent`, `NoteMotionFailed`, `CountedSince`). Tests `PolarAlignServiceTest.StopContract.cs`, `PolarAlignServiceTest.PadStop.cs`, `PolarAlignServiceTest.StopContractTimings.cs`, `TelescopeRestGotoTrackingTest` (`A_newer_GoTo_after_the_stop_is_not_aborted_by_the_raced_GoTo`, `A_newer_GoTo_the_mount_refuses_still_leaves_the_raced_GoTo_aborted`, `A_GoTo_still_stopping_the_guider_is_not_aborted_by_the_raced_GoTo`, `A_sequencer_slew_after_the_stop_is_not_aborted_by_the_raced_GoTo`).

**Related:** #2048, #2066, #2067, #2097, ADR 0022

## 2026-11-20 — Named stop reasons; an unconfirmed Polar Align stop leaves the pose unverified (`stopped_by`, `stop_unconfirmed`) (#2107, #2066, #2065)

**Endpoint(s) or area:** `polar_align.error` with reason `slew_aborted_externally` gains `stopped_by` (string, left out when the daemon did not keep the stop's reason): `user_request` (Stop Mount), `emergency_stop`, `watchdog`, `park`, `findhome`, `pad_stop`, and the new `fault_reaction` and `pose_unverified`; any `polar_align.error` gains `stop_unconfirmed` (true, left out otherwise) when the run's exit could not confirm its stop after the failure. The telescope runtime's `position_unverified_reason` and the `mount-position-unverified` Refusal's `position_unverified_reason` gain `stop_unconfirmed`. The `slew_aborted` event's `reason` can now be `fault_reaction` or `pose_unverified`. Server-internal: `MountStopReasons` (the reason constants), `ReactionMountStops` (the safety and fault reactions' shared quiet stops), `ITelescopeService.MarkPositionUnverified(reason)`, `MountPoseTrust.StopUnconfirmed` and `Flag`.

**Decision:** every sender counts its stop in the mount's stop count under its own name. The equipment-fault reaction and the safety reaction, when their park is refused because the mount's position is unverified, now stop the mount with `fault_reaction` and `pose_unverified` (they counted as `user_request`, so a polar alignment they ended said "Stop Mount"). Polar Align's `slew_aborted_externally` carries the name as `stopped_by`, and the app words the end from it in its own language (en and pt-BR; the daemon's `message` stays English, for the log and an older app). That message ends with the cut-power sentence when the run's exit could not confirm its stop, and no `mount_did_not_stop` follows it; `stop_unconfirmed` says so on its own, and the app then adds the cut-power warning in its language. A routine's lease renewal refused after a stop names the stop in its sentence. A park or Find Home dropped because a stop came after it was accepted (a second park in flight among them) names that stop in its log line. A polar alignment whose stop was not confirmed (`mount_did_not_stop`), or whose mount session changed while it ran (a reconnect, or a power cycle the daemon sees as one), marks the mount's position unverified with `stop_unconfirmed`, as #2070 does after a power loss: GoTo, Park, Find Home, polar alignment and its motor moves answer 409 `mount-position-unverified` until `POST /confirm-home`; the flag is kept per device across reconnects and restarts. `GET …/polaralign/start-plan` checks the flag before it reads the pointing, as `start` does, so a mount that wakes up reporting Home at the pole after a power cycle answers `mount-position-unverified`, not `polar-align-on-axis` (#2082). A session change is checked at each of the run's stop checks, so the flag is set while the run is still open. The run's exit and the stop path record and read the not-confirmed finding under one lock: when the exit finds it after the stop path read its finding, it is still reported, once, and the state becomes `failed` (it could be lost when the stop path had fenced the run).

**Reasoning:** #2107 (the reactions' stops read as Stop Mount), the #2066 abort contract step 4 and the #2065 ARA-10 flag (required: "the pose-unverified flag is set"), and the report race found in review of #2112. The flag reuses the #2070 trust state and its refusal, so no new store or cause is needed.

**Spec ref:** `Services/MountStopReasons.cs`, `Services/ReactionMountStops.cs`, `Services/SafetyReactionService.cs` and `Services/FaultReactionService.cs` (`StopPolarAlignQuietlyAsync`, `StopTrackingInsteadOfParkAsync`), `Services/MountPoseTrust.cs` (`StopUnconfirmed`, `Flag`), `Services/TelescopeService.PoseTrust.cs` (`MarkPositionUnverified`, `PositionUnverifiedDetail`), `Services/TelescopeService.cs` (`StoppedSinceWords`), `Services/PolarAlignService.MountStop.cs` (`StoppedFromOutsideMessage`, `NotePoseUnverifiedAfterRun`, `RunEnd`), `Services/PolarAlignService.cs` (`ExitMountOnceAsync`, `EndRoutineAsync`, `FailRoutineAsync`, `PublishErrorAsync`, `ClaimNotStoppedReportLocked`); client `lib/util/polar_align_error_text.dart`, `lib/state/polar_align/polar_align_state.dart` (`errorStoppedBy`), `lib/util/friendly_error.dart`, `lib/models/mount_status.dart` (`positionUnverifiedByStop`), `lib/screens/settings/panels/equipment_mount_panel.dart`, `lib/screens/simple/simple_device_windows.dart`. Tests `PolarAlignServiceTest.NamedStops.cs`, `TelescopePositionUnverifiedTest`, `TelescopeMoveAxisLeaseTest`, `TelescopeRestGotoTrackingTest.Two_parks_in_flight_send_one_park_and_name_the_dropped_one`.

**Related:** #2107, #2066, #2065, #2070, #2048, ADR 0014, ADR 0022

## 2026-11-20 — Polar Align says which number to trust: tracking off confirmed, `readout_caution`, `above_align` (#2072)

**Endpoint(s) or area:** `GET /api/v1/equipment/polaralign/status` (`PolarAlignStateDto`) and the `polar_align.progress` payload gain the optional `readout_caution` (string, null when sound; today only `altitude_weak`); `polar_align.error` gains the reason `tracking_not_off`; `PaResidualDto` (`guider.pa_residual`, `runtime.pa_residual`, `GET …/guider/pa-residuals`) gains the optional `above_align` (bool; null with no Polar Align result to compare, and on rows stored before #2103 added the column).

**Decision:** the live readout's §45.8 reverse projection needs a camera fixed in alt/az. The routine now sends tracking off and waits until the mount reports it off (`TrackingConfirmTimeout`, 10 s) before the first live frame, and reads it on every live frame; a mount that refuses the write (and still reads tracking on, or is not connected: a disconnected mount reads tracking off, which confirms nothing) fails at once, and one that keeps tracking or reads slewing, or starts either mid-loop, ends the run `failed` with `tracking_not_off` (the message says which). Before, the off write's answer was thrown away and nothing read it back. `readout_caution: "altitude_weak"` is set from each seed, once tracking is confirmed off, when |cos ψ| < 0.2; the status shows it only while adjusting or paused; ψ the camera's azimuth from the pole's (`PolarAlignGeometry.ReadoutCosPsi`): the readout amplifies altitude noise 5× or more there and, under the 0.1 floor, under-reads the altitude bolt. `above_align` is the #1731 rule on its own (value − 2σ > Polar Align + 2′); `reliable` is unchanged and still false when it holds. The client takes `above_align` when present and applies the same rule itself for an older daemon or a row stored without it; its wording names both causes (Dec backlash inflates the guiding figure; a shifted mount or a wrong reference deflates the Align figure) and says to run Polar Align again. Logs: EventId 4529 adds each live solve's JNOW RA/Dec and the tracking state; 4594 logs the seed pointing and cos ψ; the "PA residual from guiding" line adds the Dec rate, the Dec pulses added back (net and total ms), the hour angle and Dec, the Polar Align figure and `above_align`.

**Reasoning:** on 2026-11-19 the live readout said 0.2′ and the guiding residual two hours later said ≥ 16′. A mount that kept tracking through the live loop circles the camera about the axis at about 1.3′ a minute 5° from it, and the readout would read that as knob motion while the user chased it to zero; nothing confirmed tracking was off. The #1731 text blamed backlash alone, which cannot be told from a shifted mount without new evidence. σ propagation is out of this change (PR A, after #2082).

**Spec ref:** `Services/PolarAlignService.Readout.cs`, `Services/PolarAlignService.cs` (`SolveLoopAsync`, `GetStatusAsync`, `PublishProgressAsync`), `Services/PolarAlignService.Stages.cs` (`RunSeededAdjustAsync`), `Services/PolarAlignGeometry.cs` (`ReadoutCosPsi`), `Services/GuiderService.PaResidual.cs`, `Services/PaResidualEstimator.cs`, `Contracts/EquipmentDtos.cs`; client `lib/models/pa_residual.dart`, `lib/widgets/imaging/polar_error_rating.dart`, `lib/widgets/imaging/guiding_strip.dart`, `lib/widgets/imaging/polar_align_panel.dart`, `lib/screens/simple/simple_polar_panel.dart`.

**Related:** #2072, #1731, #1983, #2082, #2083, #2048

## 2026-11-20 — Polar Align makes one measurement per Start: `/polaralign/next` retired, `polar-align-on-axis` (#2082)


*(Superseded in part by the 2026-11-24 "Done chains" entry at the end of this log: a Start no longer takes a `stage`, the Check from the adjust loop is removed, and one run makes two measurements: the align one, and after Done the verify one.)*
*(Superseded in part by the 2026-11-24 "timed RA turns" entry at the end of this log: `POST /polaralign/next` is removed (it answers 404, no longer 409), `polar-align-on-axis` and the `on_axis` reason are removed (a start at the pole is accepted), and the `coarse` stage with its Done rule is removed. One measurement per Start stands.)*

**Endpoint(s) or area:** `POST /api/v1/equipment/polaralign/next` always answers 409; `POST /api/v1/equipment/polaralign/start` with no `stage` starts `fine` (was `coarse`, or `fine` when the coarse stage could not run); `GET /api/v1/equipment/polaralign/start-plan` gives `max_sweep_deg` = 2 × the stage's own step (`seed_rotation_deg` for coarse and fine, `check_step_deg` for check); new Refusal cause `polar-align-on-axis` (409, no parameters) at `start-plan` and `start`; new `polar_align.error` reason `on_axis`; `check_result.fine_error_arcmin` and `fine_delta_arcmin` keep their names and now compare with the last run's readout.

**Decision:** *(Superseded in part by the 2026-11-20 #2066 fresh-reads entry below: `mount_fault` is now `pointing_unknown`; a Dec past ±90° is refused, not folded.)* a Start makes one measurement and never leads into another. `coarse` and `fine` seed (three solves, two RA-motor turns) and then run the live adjust loop until Stop or Done; `check` measures and ends `checked`. The coarse → fine → check chain, its in-run turn-back (`PlanStageTurns`) and `next` are gone: `next` answers 409 every time, and a run's live loop no longer returns on it. Each Start's turns go the way its plan says (`PlanSweep`), so the session's 30° sweep limit (#2089) holds across repeated Starts and Checks. The Dec tilt (`LeaveTheAxisAsync`, 5° off the pole with the Dec motor) is deleted: a pointing within 3° of the pole (|Dec| > 87°, folded) is the `polar-align-on-axis` Refusal before the camera is taken or anything moves ("point it 2–5° from the pole"), and a run whose first reading finds the mount there since fails with `on_axis` before any turn. That first reading comes from the driver; a failed read fails the run as `mount_fault` (it used to fall back to the cache). A `start` with `stage: check` while the routine adjusts (`adjusting` or `paused`) is the adjust screen's Check: the check is planned and its confirmation checked while the loop still runs (a refusal, such as `polar-align-sweep-limit`, leaves the loop running), then the loop ends like `stop` (`polar_align.stopped`, an `aborted` session row, its readout kept), then the check starts as a new run (`polar_align.started` with `stage: check`). The loop's end is the one end request that `start` makes itself: any other (a Stop, Done, a sequence start, Guiding taking the camera, shutdown) since the call means no check starts, as for any start. That call can take as long as a Stop, so the app waits as long for it. The check keeps the loop's reading of the mount's stop count, so a stop from outside that the loop had not seen yet ends the check before it moves. Any other `start` while a run is active stays a no-op accept. The readout a check compares with is the last run's (any run that ended with one: Stop, Done, a failure, a check's verdict), in memory only like `last_result`; null when none since the daemon started. That choice is the plan's proposal; Joey may overrule it.

**Reasoning:** each Start could run up to three full measurements, each with its own turns, a Next tap apart; NINA's Three Point Polar Alignment makes one per Start and has no Dec move (#2082). A Check through the start plan is refused at the sweep limit, where the old in-run check only kept to its own run's band.

**Spec ref:** `Services/PolarAlignService.cs` (`StartAsync`, `EndAdjustForCheckAsync`, `PlanStartAsync`, `NextAsync`, `RememberRunReadoutLocked`), `Services/PolarAlignService.Stages.cs` (`StartPointingOffTheAxisAsync`, `RunCheckStageAsync`), `Contracts/Refusals/RefusalCatalog.cs`, `Endpoints/EquipmentEndpoints.cs`; client `lib/widgets/imaging/polar_align_panel.dart`, `lib/screens/simple/simple_polar_panel.dart`, `lib/services/refusal.dart`. Tests `PolarAlignServiceTest.FakeGem.cs`, `PolarAlignServiceTest.Sweep.cs`, `PolarAlignServiceTest.cs`, `RefusalHandlerTest`.

**Related:** #2082, #2048, #2089, #2072, ADR 0022

## 2026-11-20 — Polar Align camera and frames per point: `polar_align.camera`, `polar_align.frames_per_point`, `measurement_noisy` (#2082)

*(Superseded in part by the 2026-11-24 "timed RA turns" entry at the end of this log: "Rough first" (the `coarse` stage) is removed; the settings and `measurement_noisy` stand.)*

**Endpoint(s) or area:** `GET`/`PUT /api/v1/profile/polar-align` (`PolarAlignSettingsDto`) gains `camera` (`guide` | `main`, default `guide`) and `frames_per_point` (int, default 3, clamped to 1–5 on PUT and GET); a PUT with any other `camera` answers 400 (a body without the key keeps `guide`). `GET /api/v1/equipment/polaralign/start-plan` (`PolarAlignStartPlanDto`) gains `camera`. `GET /api/v1/equipment/polaralign/status` (`PolarAlignStateDto`) gains `camera` (null before the first run) and `measurement_noisy` (bool). `polar_align.started` gains `camera`; `polar_align.progress` gains `measurement_noisy`; `check_result` and `polar_align.checked` gain `noisy`. All fields are appended; an older client ignores them.

**Decision:** `camera` picks the camera of a measurement, its live loop and the Check. `guide` is the guide camera through the guider's single-frame capture, as before. `main` is the main camera with its own plate solver at `coarse_exposure_seconds`, the frames the coarse stage already used; the stage keeps its own meaning (the rough step's Done waits for the tolerance). The coarse stage ("Rough first (main camera)", offered by the app only after `seed_solve_failed`, Joey 2026-11-20) always uses the main camera, whatever the setting. A start whose camera is `main` with the main camera not connected, or with no main-camera solver, is refused (409) before the camera is taken or anything moves. The start plan's `camera` says which camera the run uses, so the confirm step can say so; the run's turns, the sweep plan (`PlanSweep`) and the confirm are the same as for any start. While a run shoots the main camera, `GET /api/v1/equipment/polaralign/frame.jpg` gives no picture (the guider's last frame is not this run's). Each point of a measurement (the three seed points, the three check points) takes `frames_per_point` frames with the mount still, averages the solves as unit vectors, and refers the point to the mean time of its solves. A frame that does not solve is retried, up to 3 failures per set; a set with no solve fails the run as before (`seed_solve_failed` or `capture_rejected`). The log has each point's solve count, failures, mean and rms scatter about the mean in arcseconds. A point whose scatter is over 3″ is retaken once (a fresh set of frames); when the retake is over 3″ too, the run goes on with the retake's mean and `measurement_noisy` is true for the rest of the run (and `noisy` on a check's verdict). A retake with no solve (a cloud) does not fail the run: the first set's mean stands for the point, flagged noisy the same way. Several frames per point at long exposures keep the mount tracking at each point for many minutes, which the start's plan cannot see: before each turn the daemon reads the RA axis's offset from the session's sweep origin (counting the tracking turn, like `PlanSweep`), and a turn that would take it past the run's limit plus 2° fails the run with the new `polar_align.error` reason `sweep_limit` before the motor runs. A single frame per point is the solve itself, scatter 0. A hand-turn run (#2083, `hand_turn`) averages its points the same way: the first point where the mount points, and points 2 and 3 once the turn is taken (the wait's still solves), as a fresh set of `frames_per_point` frames whose ids go on from the wait's; with one frame per point the solve that took the turn is the point. The hand-turn run has no motor turn, so the per-turn `sweep_limit` check does not apply to it: its own band check (`hand_turn_too_far`) stands.

**Reasoning:** each point was one plate solve, so one noisy solve went straight into the axis fit, and nothing told a noisy point from a good one (#2082: about 1.3′ rms of axis error per 1″ of solve noise at 10° turns). Averaging three frames cuts that noise, and the logged scatter is what #2072's σ will be built on. The camera setting lets a rig whose guide camera cannot solve the pole field measure on the main camera every time, not only after a failure.

**Spec ref:** `Contracts/ProfileDtos.cs` (`PolarAlignSettingsDto`, `PolarAlignCameras`), `Contracts/EquipmentDtos.cs`, `Services/PolarAlignSettingsClamp.cs`, `Endpoints/ProfileEndpoints.cs` (`PutPolarAlignSettings`), `Services/PolarAlignService.cs` (`CameraFor`, `SolveSeedFrameAsync`, `SolvePointSetAsync`, `GetLiveFrameJpegAsync`), `Services/PolarAlignService.Stages.cs` (`RunMainCameraStageAsync`, `RunCheckStageAsync`), `Services/PolarAlignGeometry.cs` (`MeanDirection`); client `lib/models/polar_align.dart`, `lib/services/profile_api.dart`, `lib/screens/settings/panels/imaging_polar_panel.dart`, `lib/widgets/imaging/polar_align_panel.dart`, `lib/widgets/imaging/polar_start_confirm.dart`, `lib/screens/simple/simple_polar_panel.dart`. Tests `PolarAlignServiceTest.FramesPerPoint.cs`, `PolarAlignGeometryTest`, `ProfilePolarAlignEndpointTest`.

**Related:** #2082, #2072, #2048, #1807, ADR 0012, ADR 0015

## 2026-11-20 — The user confirms a completed meridian flip: `POST /profile/safety/first-flip/confirm`, `first_flip_completed_utc`, the `first-flip-not-completed` refusal; `on_altitude_limit` unused (#1589)

**Endpoint(s) or area:** new `POST /api/v1/profile/safety/first-flip/confirm` (no body, no `If-Match`); `SafetyPoliciesDto` gains `first_flip_completed_utc` (date-time or null, default null) and `first_flip_pier_side_changed` (bool, default false), both appended; `POST /api/v1/profile/safety/first-flip/rearm` and `PUT /api/v1/profile/safety` change; new Refusal cause `first-flip-not-completed` (409, no parameters); `on_altitude_limit` is marked unused.

**Decision:** `first_flip_confirmed` is set only by the user, after a flip ran to the end. The flip executor no longer writes `true` when its 60 s announce ends: every flip on an unconfirmed profile announces and waits. When a flip on an unconfirmed profile returns success, the executor writes `first_flip_completed_utc` (the instant) and `first_flip_pier_side_changed` (true when the pier side changed; false when the mount reported it unknown, or the same with flip safety off, or when `meridian_use_side_of_pier` is off so nothing was compared (2026-12-01 entry), where a driver that misreports pier side would otherwise never let the user confirm) and posts a Warning notification asking the user to confirm. A failed or cancelled flip writes nothing (with flip safety on, an unchanged pier side fails the flip). The client offers Re-arm whenever a flip is confirmed or a completed flip is on record, so the user can drop a record that predates a rig change. The confirm answers 200 with the safety policies, the safety section's `ETag` and one `profile.updated { safety }`, sets `first_flip_confirmed` and keeps the record; on a confirmed profile it writes nothing; with no completed flip on record it answers 409 `reason: first-flip-not-completed`. The two new fields are daemon-owned like `first_flip_confirmed`: a PUT keeps the stored values; re-arm, a share (they are stripped), an optics-train change and a profile create (`POST /api/v1/profiles`, a clone or a body) clear all three. A stored `first_flip_confirmed: true` with no `first_flip_completed_utc` loads as false (the section's heal), since the earlier executor wrote it before any flip ran. `on_altitude_limit` stays on the wire and in the profile, but no daemon code reads it and the client no longer shows it; a later change removes it.

**Reasoning:** the old flag was written before tracking stopped or the mount slewed, so a flip that then failed still counted as confirmed, and nothing proved a flip had cleared the rig. Recording the completed flip and asking the user keeps a human check on every new rig (#1589). The unused `on_altitude_limit` promised a reaction the daemon never ran (CONTRIBUTING: fields need consumers); removing it from the wire now would break older clients' PUTs.

**Spec ref:** `Services/MeridianFlipExecutor.cs` (`AnnounceUnconfirmedFlip`, `VerifySideOfPier`, `RecordCompletedFlip`), `Endpoints/ProfileEndpoints.cs` (`ConfirmedFirstFlip`, `PreserveDaemonOwnedSafetyFields`), `Services/ProfileSections.cs` (`WithoutFirstFlip`, the safety heal), `Services/FileProfileStore.cs`, `Services/InMemoryProfileStore.cs`, `Contracts/Refusals/RefusalCatalog.cs`; client `lib/screens/settings/panels/safety_policies_panel.dart`, `lib/state/settings/safety_policies_state.dart`. PORT_PLAYBOOK §58.5, §58.8, §58.16.

**Related:** #1589, #1807, ADR 0022; tests `MeridianFlipExecutorTest`, `FirstFlipConfirmationResetTest`, `DaemonProfileWriteEventTest`, `RefusalHandlerTest`.

## 2026-11-20 — Polar Align moves only from fresh, timestamped mount reads: `polar-align-pointing-unknown`, `polar-align-pose-ambiguous`, `pointing_unknown`, `pose_ambiguous` (#2066)

*(Superseded in part by the 2026-11-24 "timed RA turns" entry at the end of this log: `polar-align-pointing-unknown`, `polar-align-pose-ambiguous`, `pointing_unknown` and `pose_ambiguous` are removed, with `IMountMotionControl.ReadPositionNowAsync`; Polar Align takes no reading to plan or to turn. `ReadNowAsync` stays for the stop's confirmation.)*

**Endpoint(s) or area:** new Refusal causes `polar-align-pointing-unknown` and `polar-align-pose-ambiguous` (409, no parameters) at `GET /api/v1/equipment/polaralign/start-plan` and `POST …/start`; `polar_align.error` gains the reasons `pointing_unknown` (replaces `mount_fault`, which is retired) and `pose_ambiguous`. Server-internal: `IMountMotionControl` (`AbortEpoch`, `SessionEpoch`, `AbortReasonSince`, `AbortSlewAsync(reason)`, the leased `MoveAxisAsync`, `PositionUnverifiedReasonAsync`, `ReadNowAsync` → `MountReading`, and `ReadPositionNowAsync`, the same reading with RA and Dec only) moves from the test project into the daemon; `ITelescopeService` extends it and Polar Align takes it instead of casting its mount.

**Decision:** every pointing Polar Align plans or moves from is a `MountReading` read from the driver now: RA and Dec as the driver reports them (never folded over the pole), Slewing (null when that read failed), pier side, the time the read began and the mount session it came from. A reading is not trusted when there is none (not connected, a failed read), it is the (0, 0) placeholder, it is older than 2 s (twice AlpacaBridge iOptron's 1 s cache), or, inside a run, it comes from another mount session than the run's (the session of the reading the user confirmed). At a start (the plan and the start itself) that is the Refusal `polar-align-pointing-unknown`, before the guide camera is taken or anything moves; in a run it fails the run with `pointing_unknown` before the next motor command (the motor is stopped and the exit confirms the stop, as for any failure). A Dec past ±90° (the Dec axis over the pole, which a synced mount can report) leaves the pier side and hour angle ambiguous: `polar-align-pose-ambiguous` at a start, `pose_ambiguous` in a run, with nothing moved. The #1536 fold (RA + 180°, 180° − Dec) is no longer applied to a reading; it stays only in the turn arithmetic (`FoldTolerantSignedTurnDeg`). The run-wide watch that ends a run on a stop from outside also ends it with `pointing_unknown` when the mount session changes (a connect, a disconnect, a fault trip), in the adjust loop too: a reconnected mount may have been moved, re-homed or swapped. A park, Find Home or Emergency Stop that came with the reconnect wins: the run ends with `slew_aborted_externally` and leaves the mount to it (its exit sends no stop that would abort the park). The stop confirmation counts a missing, placeholder or stale reading as "not confirmed". A turn's polls read the position and, since #2067, the pier side (`ReadPoseNowAsync`: no Slewing round trip to stretch the poll); its start and end readings, the plan and the stop confirmation take the full reading. The pier side Polar Align keeps for its sweep origin is a fresh reading's, never the cache's. The daemon's refresh cache (`GetCurrentPosition`, `GetInfo`) is never read by Polar Align while it turns the mount.

**Reasoning:** #2048 ARA-5. After one failed status poll the daemon's cache answers the (0, 0) placeholder; a turn planned or stopped on it, or on a reading of a mount that reconnected (and may have been power-cycled to a false Home, #2070), moves the mount a way nobody confirmed. A reading older than the driver's cache cannot say where a moving mount is. A Dec past the pole read as its folded sky point hides which side of the pier the tube is on, the input every counterweight guard needs.

**Spec ref:** `Services/IMountMotionControl.cs`, `Services/TelescopeService.FreshReads.cs` (`ReadNowAsync`), `Services/PolarAlignService.FreshReads.cs` (`ReadFreshPointingAsync`, `StartPointingJnowAsync`, `RunPointingJnowAsync`, `ThrowIfStoppedFromOutside`, `ThrowIfMountReconnected`), `Services/PolarAlignService.MountStop.cs` (`ThrowIfAbortedFromOutside`, `ReadStillnessAsync`), `Services/PolarAlignService.SweepOrigin.cs` (`PlanSweep`, `NoteMountLeft`), `Contracts/Refusals/RefusalCatalog.cs`.

**Related:** #2066, #2048, #2081, #2067, #1536, #2075, ADR 0022; tests `PolarAlignServiceTest` (`M18_*`, `Dec_over_90_reading_refuses_turns`, `The_cache_is_never_read_while_the_mount_moves`, `A_park_with_a_reconnect_*`, `A_stale_reading_never_confirms_the_stop`, `A_placeholder_reading_never_confirms_the_stop`, `A_turn_polls_the_mount_with_the_pose_read_never_the_Slewing_read`, `A_pier_flip_the_refresh_cache_missed_is_a_new_start`), `TelescopeMoveAxisLeaseTest` (`ReadNow_*`, `ReadPositionNow_*`), `RefusalHandlerTest`.

## 2026-11-20 — One motion owner: Polar Align holds the mount for its whole run; `polar-align-mount-busy`, `mount_busy` (#2066, #2065)

*(Superseded in part by the 2026-11-24 "timed RA turns" entry at the end of this log: the two readings before each turn and the `mount_busy` reason of `polar_align.error` are removed, and a start no longer reads Slewing. The motion owner and the `polar-align-mount-busy` refusal (another owner, or a guider that guides or calibrates) stand.)*

**Endpoint(s) or area:** the Refusal cause `polar-align-moving-mount` now also answers `POST /equipment/telescope/slew` (a sync too), `/park`, `/home` and `POST /plate-solve/center` for Polar Align's whole run, not only while it turns the mount (`/moveaxis` with a non-zero rate keeps the narrower rule); new Refusal cause `polar-align-mount-busy` (409, no parameters) at `GET /api/v1/equipment/polaralign/start-plan` and `POST …/start`; `polar_align.error` gains the reason `mount_busy`. Server-internal: `IMountMotionControl.MotionOwner` and `AcquireMotion(owner)` (`MotionOwners.PolarAlign`), implemented by `TelescopeService`; `ITelescopeService.ParkUnlessMotionOwnedAsync` (the `/park` endpoint's park); `IGuideCapture.AppState`.

**Decision:** Polar Align takes the mount's single motion owner before its start reading (so the turns and the sweep limit start from a pose read under it) and gives it back once the run's exit has stopped the mount (a failure's exit included; an end that gives up on a stuck run gives it back after its own stop; the next Start drains a run that never unwound). Joey decided on #2048 (2026-11-20) that it is held for the whole run, the adjust loop included, rather than only while Polar Align moves the mount as ARA-2 first said. While it is held, the REST GoTo, sync, Park, Home and Center answer `polar-align-moving-mount`; every mediator GoTo, park and Find Home (the sequencer's GoTo, Park Scope and Find Home, Center's GoTo, the meridian flip, checked before its pier-side write, an end-of-sequence park, a failed flip's safe rest) fails with that sentence before anything reaches the mount, a refused park leaving tracking as it is; and the mediator sync (Center's) is a clean "not synced". A sync is refused because it shifts the RA reading a turn steers by. The owner check and the send are one step: a move is counted while it is sent, Polar Align cannot take the owner meanwhile (its start is refused with `polar-align-mount-busy`), a REST GoTo or sync accepted before the run took the owner is dropped when it would go out, and a REST Park or Home whose checks (the position check, the guider stop) were still running when the run took the owner answers `polar-align-moving-mount` before it ends the leases, stops the guider or reaches the mount. Nothing that stops the mount is refused: Emergency Stop, Stop Mount and every AbortSlew, a pad stop (MoveAxis rate 0) and tracking off. The safety and fault parks call the telescope service's `ParkAsync`, which never checks the owner (`/park` calls `ParkUnlessMotionOwnedAsync`); they, and End Night's and the unattended shutdown's Find Home and park (the shutdown ladder, through the mediator), end Polar Align through its takeover first, which gives the owner back. A start is refused with `polar-align-mount-busy` when its fresh reading says the mount slews or gives no Slewing answer, or when the guider guides or calibrates (Guiding, Calibrating, Paused, LostLock: the custody module's definition of busy), before the guide camera is taken. Before each turn the run reads the mount twice, 1 s apart: both readings must say not slewing and agree within 0.05° in RA and in Dec, and the guider must not guide or calibrate; otherwise the run fails with `mount_busy` before the motor starts (a GoTo by the hand controller or another program, which the owner cannot see, is caught here). The second reading is where the turn starts. A reading the run cannot trust still fails it as `pointing_unknown` or `pose_ambiguous`.

**Reasoning:** #2048 ARA-2 and ARA-7. A GoTo accepted while Polar Align solved a frame between its turns ran beside the next turn: two commands drove the RA motor at once, and the turn was measured on a mount the GoTo was moving. Holding the owner only while a motor runs left that window open; Joey chose the whole run. A guider that starts guiding by its own controls would chase the turn.

**Spec ref:** `Services/IMountMotionControl.cs` (`MotionOwner`, `AcquireMotion`, `MotionOwners`), `Services/TelescopeService.MotionOwner.cs`, `Services/TelescopeService.Mediator.cs` (`RunMountCommandAsync`, `Sync`, `MeridianFlip`), `Services/TelescopeService.cs` (`SlewInBackground`), `Services/ShutdownLadder.cs` (`EndPolarAlignFirstAsync`), `Services/PolarAlignService.MotionOwner.cs` (`EnsureMountSteadyAsync`, `ThrowIfBusyAtStart`, `AcquireMountForRun`), `Services/PolarAlignService.cs` (`StartRunAsync`, `EndRoutineAsync`, `RunRoutineAsync`), `Services/MoveAdmission.cs` (`ThrowIfPolarAlignMovesTheMount`), `Services/TelescopeService.cs` (`ThrowUnlessPersonAdmitted`; #2139), `Endpoints/PlateSolveEndpoints.cs` (`CenterAsync`), `Contracts/Refusals/RefusalCatalog.cs`.

**Related:** #2066, #2065, #2048, #2097, ADR 0022; tests `PolarAlignServiceTest` (`Polar_Align_holds_the_motion_owner_for_the_whole_run_and_a_GoTo_meanwhile_is_refused`, `A_GoTo_accepted_mid_solve_does_not_run_beside_the_next_turn`, `A_run_that_fails_by_itself_gives_the_motion_owner_back`, `M21_*`, `M10_*`, `A_mount_moved_between_the_two_readings_*`, `A_guider_that_starts_guiding_mid_run_*`, `A_start_on_a_slewing_mount_*`, `Polar_Align_reads_its_start_pose_only_once_it_holds_the_mount`, `A_Stop_of_a_stuck_run_*`, `A_Start_that_drains_a_run_*`, `The_two_readings_before_a_turn_*`), `TelescopeMotionOwnerTest`, `TelescopeMeridianFlipSlewTest` (`A_flip_while_Polar_Align_holds_the_mount_*`), `EquipmentEndpointsSlewTest`, `CenteringEndpointTest`, `GuideCaptureSeamTest`, `RefusalHandlerTest`.

---

## 2026-11-20 — #2071 the mount clock recheck writes again after a failed write; a polar-align start waits for a clock push

**Endpoint(s) or area:** `POST /api/v1/equipment/polaralign/start` (every stage, and the Check from the adjust loop); the daemon's mount clock check (`mount-clock-not-verified`). No wire shape changes.

**Decision:** the 30 s recheck of an unverified mount clock now writes the mount's `UTCDate` again, from the trusted time only, whenever no trusted time has landed in the mount's clock: never written (the mount was slewing, or no trusted time had reached it), a write that failed (a transient bridge or driver error; a driver that does not implement the write is only read), or a mount that still cannot report its `UTCDate` (AlpacaBridge's "not established"). Before, only the first two were written again, so a connect whose write failed once kept the gate closed for the whole session on an NTP-only rig with no app. A host clock step counts as a push from the moment the check goes unverified, so a GoTo, Sync or Center in that instant waits for the push instead of being refused. A polar-align start now waits for a clock push in flight, up to 10 s, as GoTo, Sync and Center do, then answers 409 `mount-clock-not-verified` only if the check still fails; with no push in flight a closed gate refuses at once. A Check pressed in the adjust loop while the gate is closed answers 409 and leaves the loop running: the mount is not stopped.

**Reasoning:** the #2087 review: a read-only recheck could never open a gate the first write failed to open, and the polar-align start was the one move that did not wait for the push the app's connect starts.

**Spec ref:** `Services/TelescopeService.MountClock.cs` (`MountClockCheck.WriteOwed`, `WatchMountClock`), `Services/PolarAlignService.cs` (`StartRunAsync`, `EndAdjustForCheckAsync`). Tests `MountClockTest`, `PolarAlignServiceTest.MountClock.cs`.

**Related:** #2071, #2087, ADR 0022

---

## 2026-11-20 — Polar Align turns RA by hand: `hand_turn` on start, `polar_align.hand_turn`, `hand_turn_wait` (#2083)

*(Removed by #2170: see the 2026-11-21 #2170 entry at the end of this log. Nothing in this entry is live.)*

**Endpoint(s) or area:** `POST /api/v1/equipment/polaralign/start` body gains `hand_turn` (boolean, default false); `GET /api/v1/equipment/polaralign/status` gains `hand_turn` (the current or last run turned by hand) and `hand_turn_wait` (`PolarAlignHandTurnDto`, null unless a hand-turn run waits for the user's turn); new WebSocket event `polar_align.hand_turn { point, direction, target_deg, turned_deg?, waiting }`; `polar_align.started` gains `hand_turn`; `GET /api/v1/equipment/polaralign/start-plan` gains `hand_turn_available` (bool; an older daemon leaves it out, and a client must then offer no hand turn, because that daemon would ignore `hand_turn` and use its motor); new Refusal cause `polar-align-already-running` (409, no parameters) at `POST /api/v1/equipment/polaralign/start`, the twenty-third cause of the `RefusalReason` enum (after `mount-clock-not-verified`). New Refusal cause `polar-align-clutch-turned` (409, no parameters) at `POST /api/v1/equipment/polaralign/start` (a motor start, and the adjust screen's motor Check), the twenty-fourth cause of the `RefusalReason` enum (after `polar-align-already-running`); new `polar_align.error` reason `hand_turn_too_far`. Server-internal: `IMountMotionControl.SyncEpoch` (the syncs the mount accepted; `TelescopeService` counts them, and Polar Align reads it through its motion seam).

**Decision:** NINA's manual mode, chosen per run in the confirm step, never stored in the profile. A start with `confirmed` and `hand_turn` true makes the same one measurement (#2082), fit and live loop as a motor run, but the user turns the RA axis by hand (the hand pad, or the clutch open) about the step between the three solves. The run asks for each turn (`polar_align.hand_turn`, `waiting` true, the way the user confirmed in the plan), solves frame after frame and reads the mount's RA after each solve. A solved RA change is an angle about the celestial pole, not about the RA axis: with a polar error of a few degrees a true 10° turn can read anywhere from backwards to 40°, so the solves never give the turn's angle. When the mount's reading has moved 1° or more (beyond tracking) since the last point, the axis turned with it (the hand pad): `turned_deg` is the reading's turn that way (negative: the other way), and the turn is taken at 80 % of the step. When the reading stands (the clutch is open), `turned_deg` is null (no angle is claimed, and the app shows no "other way"), and the turn is taken once the solved pointing has moved at least what 80 % of the step moves it at the least distance from the axis the run allows for (its distance from the pole less 3°, at least 1°). Either way the mount must have stopped: with the hand pad two solves in a row agree within 0.1°; with the clutch open, where near the pole a small nudge moves the solves that far, three in a row must, and 5 s must have gone since the turn was asked. A frame whose mount read fails is not measured (a failed read says nothing about the clutch: only a reading read at both ends that stood is a clutch turn), nor is a frame where the mount's tracking changed. Each frame's mount read is a fresh position read (#2066), bounded at 3 s: one that times out, gives no answer, the (0, 0) placeholder or a reading older than 2 s is such a failed read; a mount that reconnected since the start ends the run (`pointing_unknown`), and a Dec past ±90° fails it (`pose_ambiguous`), as for a motor run. A last event with `waiting` false says the point is in. A turn that takes the axis more than the measurement's two turns plus 2° from its first frame, either way, fails the run with `hand_turn_too_far`: by the reading with the hand pad, and with the clutch open by the least turn the solved distance needs with the camera at its furthest from the axis (its pole distance plus 3°). A clutch turn leaves the mount's reading off by the user's turns: Polar Align forgets the session's sweep origin and where it left the mount (both are readings), and refuses a start that turns RA with the motor with `polar-align-clutch-turned` until the mount accepts a sync (a plate solve's, Center's) or reconnects; a hand-turn start goes ahead; the run's exit does not record where it left the mount while that clutch turn stands. A Stop, Done or Guiding taking the camera clears `hand_turn_wait` from the status with the run. It waits as long as the user needs; Stop ends it. Both turns go the way the start's plan says (`PlanSweep`, #2089), as a motor run's do; `point` is 2 or 3. Such a run sends the mount no motor move, no GoTo and no Find Home, never drives a Polar Aligner's motors (with a host-driven Polar Aligner the correction shows `manual`, as with auto off), never turns tracking on while it runs. A start within 3° of the pole is refused with `polar-align-on-axis`, and a run whose first reading finds the mount there fails with `on_axis` before anything is asked, as for a motor run (one refusal, one failure reason for both). It still turns tracking off for the live adjust loop (the §45.8 readout needs the camera still in alt/az), and its exit is every run's: it stops the mount, and gives back the tracking the run found only where every run does (a finished run with `stop_tracking_when_done` off, or Guiding taking the camera); otherwise tracking ends off. A Start while a run is active stays a no-op accept when it confirms the same way of turning, and is refused with `polar-align-already-running` when it confirms the other (`hand_turn` true while the motor turns the mount, or the reverse): two devices, or a stale Start card. A Check from the adjust loop (`stage: check` while adjusting or paused) is a new run, not a retry: it ends the loop as a motor Check does, and the check turns by hand or with the motor as its own confirmation says, whatever the loop's run did. The fit leaves out the cross-check against the mount's reported turns (the mount's reading does not move with the clutch open); the pointings must still sit 1° or more off the axis and each solved turn be 1° or more. The check's `turn_mismatch_deg` is 0 in a hand-turn run. The mount must still be connected and the start confirmed, as for a motor run.

**Reasoning:** a rig whose mount cannot be trusted to move itself (or the first night on a new mount) can still be polar-aligned with no automated motion at all, as in NINA. Per run, so it does not touch the polar-align profile section another change is moving to the section pattern (#1807).

**Spec ref:** `Services/PolarAlignService.HandTurn.cs` (`ThreePointsByHandAsync`, `WaitForHandTurnAsync`, `MeasureHandTurn`, `HandTurnDeg`, `FitThreePointByHandOrFail`, `NoteClutchTurned`, `ThrowIfClutchTurned`), `Services/IMountMotionControl.cs` and `Services/TelescopeService.cs` (`SyncEpoch`), `Services/PolarAlignService.SweepOrigin.cs` (`NoteMountLeftAfterStopAsync`), `Services/PolarAlignService.Stages.cs` (`RunSeededAdjustAsync`, `RunCheckStageAsync` branch on `RunBand.HandTurn`), `Services/PolarAlignService.Aligner.cs` (`CorrectAsync`), `Contracts/EquipmentDtos.cs` (`PolarAlignStartRequestDto.HandTurn`, `PolarAlignStartPlanDto.HandTurnAvailable`, `PolarAlignHandTurnDto`), `Contracts/Refusals/RefusalCatalog.cs` (`PolarAlignAlreadyRunning`, `PolarAlignClutchTurned`), `Contracts/WsEvents/WsEventCatalog.cs` (`PolarAlignHandTurn`); client `lib/widgets/imaging/polar_start_confirm.dart`. Tests `PolarAlignServiceTest.HandTurn.cs`, `EquipmentEndpointsPolarAlignTest`.

**Related:** #2083, #2082, #2048, #2089

## 2026-11-20 — Polar Align reports each fit's uncertainty: `*_sigma_arcmin`, the verdict rates error + 2σ, `align_sigma_arcmin` (#2072)

**Endpoint(s) or area:** `GET /api/v1/equipment/polaralign/status` (`PolarAlignStateDto`) gains `current_sigma_arcmin`, `azimuth_sigma_arcmin` and `altitude_sigma_arcmin` (null whenever the matching error is null). `polar_align.progress` gains `altitude_sigma_arcmin`, `azimuth_sigma_arcmin` and `total_sigma_arcmin`. `check_result` and `polar_align.checked` gain the same three, and their `verdict` band is now taken on `total_error_arcmin` + 2 × `total_sigma_arcmin`. `GET /api/v1/equipment/guider` (`runtime.pa_residual`) and `guider.pa_residual` (`PaResidualDto`) gain `align_sigma_arcmin`. `POST /api/v1/equipment/polaralign/complete` is unchanged (the rough step still answers 409 only while the error itself is outside `target_tolerance_arcmin`). The `polar_alignments` table gains `final_sigma_arcmin` and the `pa_residuals` table `align_sigma_arcmin` (NULL on older rows), so `GET …/guider/pa-residuals` lists each row with the σ it was judged by. All fields are appended; an older client ignores them.

**Decision:** each point of a measurement carries the 1σ of its mean per axis on the sky: the rms scatter of its `frames_per_point` solves about their mean divided by √(2(n − 1)) (`PolarAlignGeometry.MeanStandardErrorArcsec`). A point is never counted surer than the solver's precision of a mean of its n solves: a single solve's floor is 0.15 px × the frame's pixel scale per axis (`PolarAlignService.SolvePrecisionPx`, `SingleSolveFloorArcsec`; the scale is the one the solver was given, guide optics × binning for the guide camera, main optics × plate-solve binning for the main camera, carried on `PolarAlignSolveOutcome.PixelScaleArcsec`), 1″ when the scale is unknown (`SingleSolveSigmaFloorArcsec`), and a point of n solves never counts under that floor over √n (`PointSigmaArcsec`: a few solves that agree give a small-sample scatter far under the truth, down to 0). The log marks a floored point `(floor)` and names the floor used (`σ floor 0.15 px × 4.00″/px = 0.60″ per axis`, or `1.00″ per axis (pixel scale unknown)`). A hand-turn run's points carry theirs the same way; with tracking off, each solve of a point is first moved to the point's mean time by the Earth's turn (`AveragePointSolves`), so the drift is not counted as scatter. At the defaults (1′ tolerance, 10° turns, 3 frames per point) and the 1″ fallback, the floor alone gives about 0.8′ of 1σ, so error + 2σ stays over the tolerance however small the error; 20° turns cut the σ about four times. The status gives each σ rounded to 0.01′ as `polar_align.progress` does. The three points' σ are carried through the three-point fit by linear propagation (`PolarAlignGeometry.AxisErrorSigma`): the Jacobian of the altitude and azimuth errors against each point's east and north offset, by central differences of 1″ through the fit itself. The total's 1σ is √(σ_alt² + σ_az²), the rms length of the error vector. The live readout keeps the seed fit's σ for the whole loop (each live frame adds its own solve noise, about 1/80 of the fit's term, which is left out); a check's verdict carries its own. The seed fit's log line (EventId 4528) and the check's (4539) carry the σ, the axis, the three solves with their σ and the floor used; the run's end (4530) carries the final σ. Joey's decisions (2026-11-21): Done is not held by the σ, in the clients or the daemon (the pre-existing gates stand: the clients offer Done once the error is inside the tolerance, and the daemon refuses a rough-step Done outside it). The clients say "inside your tolerance" (Standard Mode, Simple Mode, the Polar Aligner's converged line) only when error + 2σ ≤ tolerance; while only the error is inside, they say the measurement can't confirm the alignment and suggest larger turns. The Check's verdict band (`VerdictFor`) rates error + 2σ, both at 0.01′ (`RatedErrorArcmin`), and the clients' badges and Simple Mode's checked line rate the same, so 0.2′ ± 1.3′ reads `very_good`, not `excellent`. The Polar Aligner still stops correcting once the error is inside the tolerance (more moves cannot shrink a fit's σ). The guiding residual's `above_align` (#1731) uses the combined uncertainty when the Polar Align result carries a σ: the lower bound is above the result by more than 2·√(`uncertainty_arcmin`² + `align_sigma_arcmin`²); a row without one keeps the old rule (value − 2σ more than 2′ above the result).

**Reasoning:** on 2026-11-19 the live readout said 0.2′ and guiding two hours later said at least 16′ (#2072). A readout with no uncertainty could not say whether 0.2′ was a good fit or a noisy one. Linear propagation is exact to well under the readout's 0.1′ for arcsecond offsets on 5°–30° turns, deterministic (no seed), and costs 12 fits; a Monte Carlo would need thousands and adds its own sampling noise. A floor in pixels follows the camera: a coarse guide scope cannot claim the precision of a long focal length. The σ only covers what each point's frames show: mount motion between points is not in it.

**Spec ref:** `Services/PolarAlignGeometry.cs` (`MeanStandardErrorArcsec`, `AxisErrorSigma`), `Services/PolarAlignService.Uncertainty.cs` (`SolvePrecisionPx`, `SingleSolveSigmaFloorArcsec`, `SingleSolveFloorArcsec`, `PointSigmaArcsec`, `AveragePointSolves`, `FitUncertaintyFor`, `RatedErrorArcmin`), `Services/PolarAlignFrameSolver.cs` (`PolarAlignSolveOutcome.PixelScaleArcsec`, `SolveAsync`), `Services/MainCameraPointingSolver.cs` (`CaptureAndSolveAsync`), `Services/PolarAlignService.cs` (`SolvePointSetAsync`, `GetStatusAsync`, `PublishProgressAsync`, `WriteSessionRowBestEffortAsync`), `Services/PolarAlignService.Stages.cs` (`RunSeededAdjustAsync`, `AdjustFromSeedAsync`, `CheckResultFor`, `VerdictFor`, `FinishCheckedAsync`), `Services/PolarAlignService.HandTurn.cs`, `Services/GuiderService.PaResidual.cs` (`AboveAlign`), `Services/SqlitePolarAlignmentLog.cs`, `Contracts/EquipmentDtos.cs`; client `widgets/imaging/polar_align_readout.dart` (`polarAligned`, `polarUnconfirmed`, `polarUnconfirmedText`), `widgets/imaging/polar_error_rating.dart` (`polarRatedArcmin`, `polarCheckVerdict`), `widgets/imaging/polar_align_panel.dart`, `screens/simple/simple_polar_panel.dart`, `widgets/imaging/polar_aligner_block.dart`, `models/pa_residual.dart`.

**Related:** #2072, #2048, #2082, #2099, #1731

---

## 2026-11-20 — Polar Align's turn guards: `slew_stalled`, `slew_timeout`, `dec_moved`, `pier_changed`, `turn_mismatch`, `pier_flip`, `dec_spread_arcsec` (#2067, #2081, #2083)

*(Removed: see the 2026-11-24 "timed RA turns" entry at the end of this log. Only `IMountMotionControl.MatchMoveAxisRate` (the rate is never rounded up) is live.)*

**Endpoint(s) or area:** `polar_align.error` gains the reasons `slew_stalled` and `slew_timeout` (a stalled or slow turn: both were `slew_failed`, which now means only a refused motor command or a mount with no motor rate at or below the one asked for), `dec_moved`, `pier_changed`, `turn_mismatch` and `pier_flip`; `mount_did_not_stop` is also the reason of a turn whose mount ran on past its step and did not stop when told. `GET /api/v1/equipment/polaralign/status` (`PolarAlignStateDto`) and the `polar_align.progress` payload gain the optional `dec_spread_arcsec` (number, arcseconds; null unless the seed's spread is over 2″; on the status only while adjusting or paused); the check result (`check_result` on the status, the `polar_align.checked` payload) gains the same field for the check's three points. Server-internal: `IMountMotionControl.ReadPoseNowAsync` (RA, Dec and pier side, no Slewing) and `MatchMoveAxisRate(axis, requested)` (the fastest rate the mount offers at or below the request, never above; null when none), implemented by `TelescopeService` (`MatchMoveAxisRateAtOrBelow` over the axis's AxisRates bands); `PolarAlignSolveOutcome.PositionAngleDeg`.

**Decision:** *(Superseded in part by the 2026-11-21 #2081 entry below: the wrong-way reversal is removed; a turn more than 0.5° the wrong way stops the motor and fails the run as `turn_wrong_way`.)* every RA turn Polar Align makes with the motor is guarded (`PolarAlignService.MoveGuards.cs`). It runs at the fastest rates the mount offers at or below NINA's 3°/s and 1°/s, never rounded up (#2083; an iOptron's 1°/s request runs at 0.53°/s, not 1.07°/s); a mount with none at or below one of them fails with `slew_failed` before the motor starts. Its time bound is twice its planned travel time at those rates (NINA's MoveTimeoutFactor) plus 2 s for the reading's lag: 12.7 s for a 10° turn at 3°/s and 1°/s, where it was 45 s; past it the turn fails `slew_timeout`. Its stall window is 2 s without 0.05° of progress (was 10 s): `slew_stalled`. Both are timed from when the mount took the motor command, on the monotonic clock (a wall clock that steps back, chrony or a UTCDate write, never holds them off); so is the settle. Each poll (every 250 ms) reads the position and the pier side through `ReadPoseNowAsync`: a Dec reading more than 0.1° from the turn's start (`dec_moved`; an RA turn should not move it, tighter than ARA-11's 1°), a pier side that differs from the start's while both are known (`pier_changed`), or an RA reading that changed by more than twice the fast rate times the time since its last change plus 1° (a jump, `turn_mismatch`, checked first and never followed by the wrong-way reversal) stops the motor and fails the run. When the reading reaches the step the motor is stopped and the turn waits for the mount to stand still on fresh full readings (two, 2.5 s apart — longer than the 2 s the HAE29C's readings trailed its motor on AlpacaBridge, #2166 rig check, where it was 1.5 s — both not slewing and within 0.05°), checking each reading like a poll; *(2026-11-22, #2166 rig check: the motor also stops once the rates commanded times how long they ran reach the step, whatever the reading says, so a reading that trails the motor no longer adds the rate times its lag to the turn; the settled reading then says where it ended, a turn it shows short by more than 0.1° gets a top-up for the rest under the same guards and time bound, and one whose reading made no progress for the second half of the move and settled under half of what the motor was told fails `slew_stalled`. 2026-11-23 rig check (#2189, a 3.6° Dec move ran on to 5.33° off the pole): the clock also ends the fast phase where the slow zone starts (the reading alone kept the motor fast past it), and the clock's stop never waits on a read: a read that blocks past the due time loses the race and the motor stops; after a stop by the clock a segment whose last reading was current (the settle finds the mount within 0.05° of it) and that settled under 80% of its commanded travel, by more than its rate times a 0.5 s ramp allowance, on a reading no longer moving fails `slew_stalled` with no top-up; a segment with no completed reading or a stale one (a lag, a cached sample), or a shortfall a slow motor start explains, gives no verdict and is topped up (nothing is commanded toward a soft limit again), and a reading still moving (a mount slower than its speed) gets its top-ups to the time bound.)* the motion stays marked until then, so a Stop meanwhile still sends AbortSlew whatever an early "not slewing" says (ARA-3). A mount that runs on more than 2° past the step, or does not stand still within 8 s, did not obey the stop: the confirmed stop (AbortSlew, MoveAxis 0, fresh reads) goes out at once (unless a Stop, Emergency Stop or a park took the mount meanwhile: then the run sends nothing more, as its exit does), and the run fails with `turn_mismatch` when it is confirmed or `mount_did_not_stop` (with the cut-power sentence) when it is not. The turn must then have arrived: its RA-reading turn within max(2°, 10%) of its step and its Dec within 1° of the start, else `turn_mismatch` (ARA-12). Between two consecutive frames of a seed or a check the solved position angle must change as an RA turn changes it: within 10° of 0° (an RA turn of an equatorial mount keeps it: Joey's rule on #2048, 2026-11-20), or within 10° of the change the geometry predicts for the turn (either sign, for the solver's angle convention). The prediction turns true north with the axis that takes the first frame's centre to the second's by the mount's own RA turn: the camera turns about the mount's RA axis, not the true pole, so on a roughly aligned mount near the pole (a field 3° from an axis 2° off the pole) the angle swings by up to ~20° in a 10° turn although nothing flipped. Within 10° of 180° from either the mount flipped (`pier_flip`), anything else is `turn_mismatch`; both are checked before the next turn, and the failure's exit leaves tracking off. A point of several frames (`frames_per_point`, #2082) is checked on its frames' circular mean angle. A hand-turn run (#2083) has no motor turn, so none of the turn guards above applies to it; its frames get the same field check after the fit, each step's solved turn about the fitted axis standing in for the mount's turn (with the clutch open the reading does not move). After the three points the mount's Dec spread is logged, and a spread over 2″ (NINA's warning) is `dec_spread_arcsec` on the live readout or the check's verdict; both UIs show it. The wrong-way reversal of #2063 is unchanged here (#2081's direction setting removes it).

**Reasoning:** #2048 ARA-11 to ARA-13, #2081 rows 10–12, #2083's "never round the rate up". A reading that froze let the motor run for the whole 10 s stall, about 21° at iOptron's 2.13°/s; a 45 s time bound let a slow or slipping mount run on far past its step; nothing read Dec or the pier side while RA turned; a motor stop the mount ignored was only noticed by the lease; the solves never cross-checked the field's rotation. A pier flip is a 180° turn of the field, which the solves see whatever the mount reports.

**Spec ref:** `Services/PolarAlignService.MoveGuards.cs`, `Services/PolarAlignService.Stages.cs` (`MoveAxisUntilAsync`, `RunSeededAdjustAsync`, `RunCheckStageAsync`, `FinishCheckedAsync`), `Services/PolarAlignService.FreshReads.cs` (`MountReadKind`), `Services/IMountMotionControl.cs`, `Services/TelescopeService.FreshReads.cs` (`ReadPoseNowAsync`, `MatchMoveAxisRate`, `MatchMoveAxisRateAtOrBelow`), `Services/PolarAlignFrameSolver.cs` (`PolarAlignSolveOutcome`), `Contracts/EquipmentDtos.cs` (`PolarAlignStateDto.DecSpreadArcsec`, `PolarAlignCheckResultDto.DecSpreadArcsec`).

**Related:** #2067, #2081, #2083, #2048, #2063; tests `PolarAlignServiceTest` (`A_frozen_reading_*`, `An_RA_reading_that_freezes_mid_turn_*`, `A_mount_slower_than_its_rate_*`, `The_daemons_turn_bound_*`, `The_turn_runs_at_the_mounts_fastest_rates_*`, `A_mount_with_no_rate_at_or_below_*`, `A_Dec_that_drifts_*`, `A_pier_side_that_changes_mid_turn_*`, `M12_*`, `A_turn_whose_settled_reading_*`, `M13_*`, `M33_*`, `Stop_during_settle_after_early_Slewing_false_aborts`, `M05_*`, `Frames_whose_field_stays_within_10_degrees_*`, `A_Dec_spread_over_2_arcsec_*`, `A_check_with_a_Dec_spread_*`), `TelescopeMoveAxisClampTest`, `TelescopeMoveAxisLeaseTest` (`ReadPoseNow_*`, `MatchMoveAxisRate_*`).

---

## 2026-11-21 — Polar Align pre-flight list: `GET /polaralign/preflight`, per-mount clearance, `polar-align-clearance-not-confirmed` (#2068, ADR 0022)

*(Removed: see the 2026-11-24 "timed RA turns" entry at the end of this log. Nothing in this entry is live.)*

*(The `hand_turn` query and the `polar-align-clutch-turned` cause named here were removed by #2170: see the 2026-11-21 #2170 entry at the end of this log.)*

**Endpoint(s) or area:** new `GET /api/v1/equipment/polaralign/preflight?stage=` → `PolarAlignPreflightDto { ready, checks: [{ id, status: ok|warn|fail|unknown, detail }], planned: { stage, direction?, turn_step_deg, check_step_deg, turns, max_sweep_deg, new_origin?, origin_offset_deg?, sweep_limit_deg?, max_cw_angle_deg, start_cw_angle_deg?, min_altitude_deg? }, mount_key? }` (always 200; 400 for an unknown stage). The polar-align profile section (`GET/PUT /api/v1/profile/polar-align`) gains `mount_clearance` (null or a map from the mount's key to `{ max_cw_angle_deg, clearance_confirmed, confirmed_max_cw_angle_deg }`, the last null while not confirmed). `GET /polaralign/preflight` and `GET /polaralign/start-plan` take `hand_turn` (query, boolean, default false): the list and the plan of a Turn RA by hand start. New Refusal cause `polar-align-clearance-not-confirmed` (409, parameter `max_cw_angle_deg`), the twenty-fifth cause of the `RefusalReason` enum (after `polar-align-clutch-turned`), at `POST /polaralign/start` and `GET /polaralign/start-plan`. `GET /polaralign/start-plan` now also refuses with `mount-clock-not-verified`, as Start does, after waiting (up to about 10 s) for a mount clock push in flight, as Start waits. A `PUT /profile/polar-align` without `mount_clearance` (or with null) keeps the stored entries; `{}` clears them. A confirmed entry whose `max_cw_angle_deg` is outside 10–75 is a 400; an unconfirmed one is clamped.

**Decision:** one evaluator (ARA-18) lists every check a start makes, in its order: `mount_connected`, `mount_parked`, `site_latitude`, `site_longitude_lst`, `mount_clock_or_site` (#2087's mount clock gate; no second SiderealTime read), `pose_verified` (#2070), `clearance_confirmed`, `start_pointing` (the confirm step's plan from a fresh reading, with its refusals), `mount_type`, `can_move_axis`, `motionsafety`, `pier_side`, `pose_envelope`, `start_cw_angle`, `turn_step`, `aligner`, `mount_limits`. It never throws: a read that fails is its check's status. Start, start-plan and the adjust screen's Check refuse on the first `fail`, with that check's own cause (the mount not connected and no site latitude keep their plain 409; parked, the mount clock, the position, the pointing and the sweep keep their declared causes). Start takes the mount's motion owner (#2066) before the list reads the mount, so the start pointing is read under it; when another owner holds it (or a GoTo, park, Find Home or sync is being sent), Start refuses with `polar-align-mount-busy`, ranked after the checks up to `pose_verified` and before `clearance_confirmed`. A mount that slews or a guider that guides fails `start_pointing` with `polar-align-mount-busy`. `warn` and `unknown` never refuse: `mount_limits` is always a `warn` (set the mount's own limits), and the checks #2065 and #2083 add read `unknown` with the issue named in `detail` until they land; `planned.start_cw_angle_deg` and `planned.min_altitude_deg` are null until then. The clearance (ARA-8) is kept per mount, keyed by the identity the daemon already keeps per device (the Alpaca UniqueID, `TelescopeInfo.DeviceId`; else the mount's name; else `unidentified-mount`), and `mount_key` names the connected mount's key so the app writes that entry. A mount with no entry reads `max_cw_angle_deg` 60 and not confirmed: the daemon owns the defaults (ADR 0012), and every read and write holds the limit at 10–75° (a write refuses a confirmed limit outside it: a confirmation is for the limit the user checked). A PUT with no `mount_clearance` keeps the stored one, so an app from before the field does not wipe every mount's confirmation when it saves the exposure. A share strips `mount_clearance`. Joey decided on 2026-11-21: (1) the clearance check refuses every motor start (Start, start-plan, the adjust screen's motor Check, Rough first) and is a `warn` for a hand-turn start (`hand_turn: true` on Start or the adjust screen's Check, `?hand_turn=true` on start-plan and preflight), which sends the mount no move (#2083); the app reads the hand-turn list, so Start stays on and its confirm step offers Turn RA by hand alone while the clearance is not confirmed. (2) A confirmation is for one limit: an entry is confirmed only while `confirmed_max_cw_angle_deg` equals `max_cw_angle_deg`, and every read and write (`PolarAlignSettingsClamp`) stores any other entry not confirmed (`confirmed_max_cw_angle_deg` null). So a PUT that changes the limit and carries the old confirmation along (a client that copied the entry) is not confirmed; the same PUT confirming the new limit (`confirmed_max_cw_angle_deg` set to it) is. Take back is a PUT with `clearance_confirmed: false`. (3) The confirmation stays per mount inside each profile, and the app's Start stays on while the list loads or cannot be read.

**Reasoning:** the user sees, before tapping Start, every check the rig would refuse on, and the rig refuses on exactly that list, so the two never disagree. No Polar Align motion until the user has checked the counterweight and cable clearance of that mount (#2048, ARA-8); per mount because the clearance belongs to the mount and its pier, not to the profile. The rows that need the counterweight model and the pose envelope are present from the start so the app's list does not change shape when they land.

**Spec ref:** `Services/PolarAlignPreflightEvaluator.cs` (`EvaluateAsync`, `MountKey`, `ClearanceFor`), `Services/PolarAlignService.Preflight.cs` (`GetPreflightAsync`, `EvaluatePreflightAsync`, `ThrowOnFirstFailure`), `Services/PolarAlignService.cs` (`GetStartPlanAsync`, `StartRunAsync`, `EndAdjustForCheckAsync`), `Services/PolarAlignSettingsClamp.cs`, `Services/ProfileSections.cs`, `Contracts/EquipmentDtos.cs` (`PolarAlignPreflightDto`, `PolarAlignPreflightChecks`). Tests `PolarAlignPreflightEvaluatorTest`, `PolarAlignServiceTest.Preflight.cs`.

**Related:** #2068, #2048, #2065, #2083, #2087, ADR 0012, ADR 0015, ADR 0022

---

## 2026-11-21 — The meridian clearance limit: `clearance_limit_enabled`, `clearance_max_altitude_deg`, the `above-clearance-limit` refusal (#1589, ADR 0022)

**Endpoint(s) or area:** `GET`/`PUT /api/v1/profile/safety` (`SafetyPoliciesDto` gains `clearance_limit_enabled`, boolean, default false, and `clearance_max_altitude_deg`, number, default 80; the PUT answers 400 `application/problem+json` for a `clearance_max_altitude_deg` that is not above 0 and under 90, whether or not the limit is on); `POST /api/v1/equipment/telescope/slew` (new Refusal cause `above-clearance-limit`, 409, extensions `altitude_deg` and `limit_deg`, the twenty-sixth cause of the `RefusalReason` enum, after `polar-align-clearance-not-confirmed`). Server-internal: `ClearanceGuard`, `MountClearanceWatch` (a hosted service), the mediator slew core, `MeridianFlipExecutor`, `IMountClockGate.MountSiderealTimeHours` (the mount's own LST, which the watch uses while the mount's clock is unverified).

**Decision:** one per-profile clearance limit, the highest altitude the rig may point at, off by default (D9): a new profile and an upgraded one (a `profile.json` without the keys) read it as off with 80°, and nothing changes until the user turns it on. A share file carries both keys as they are. While it is on, a slew (not a sync) whose target is at or above the limit refuses with `above-clearance-limit` and dispatches nothing; the horizon check runs first and `force` does not bypass it. The mediator's slew core (a sequence GoTo, a Center iteration, the meridian flip's goto, checked before the pier-side write) fails the instruction with the same sentence and publishes no op fault. The flip does not start when the target will be at or above the limit at the flip (predicted at now plus the time to the flip, run whether or not `flip_safety_enabled` is on): no state is touched, the run halts as on a failed flight check, and the status reads "Flip refused: …". `MountClearanceWatch` reads the mount's cached position every 5 s; a connected, tracking, unparked, still mount at or above the limit has its tracking stopped (through the mediator, so the §42.2 tracking-lost watch sees a commanded stop), its guiding stopped, every active run paused at its next instruction boundary (a daemon pause, not awaiting the user, so the §58.12 unattended shutdown does not start from it) and one Critical Safety notification. It never slews, parks or unparks. A mount still tracking on the next tick gets the stop again with no second notification; the episode ends when tracking reads off or the mount is under the limit, so tracking turned back on above it is stopped and reported again. At the limit counts as reached. The altitude comes from the RA and Dec as given and the profile site (the J2000/JNow difference is well under 0.5°); a missing site or a failed read lets the move through, as the horizon check does. A slewing mount is left to its target check; a pad move (MoveAxis) and the path of a slew are not checked. While the #2071 mount clock check has not verified the mount's clock, the watch takes the hour angle from the mount's own sidereal time (its RA follows its own clock); a mount that reports none is not judged until its clock is verified. The safety PUT replaces the record as before: a body without the two keys (a client from before this change) stores the limit as off with 80°.

**Reasoning:** on 2026-11-05 the CM4 (iOptron HAE29C, rotator at PA 72°) came close to the mount while it tracked M33 near the zenith, 30 minutes before any flip was due; the only altitude limit was the horizon floor. A maximum altitude is the issue's first ask, does not depend on the pier side or the hemisphere, and covers that case. Off by default so no rig changes behaviour until the user has measured its limit.

**Spec ref:** `Services/ClearanceGuard.cs`, `Services/MountClearanceWatch.cs`, `Services/MoveAdmission.cs` (`LimitRefusal`, `MoveRule.Clearance`; #2139, #2140), `Services/TelescopeService.cs` (`SlewAdmittedAsync`), `Services/TelescopeService.Mediator.cs` (`ThrowIfPastALimitAsync`), `Services/MeridianFlipExecutor.cs` (`ClearanceFlightCheck`), `Endpoints/ProfileEndpoints.cs` (`ClearanceLimitRangeError`), `Contracts/ProfileDtos.cs` (`SafetyPoliciesDto`), `Contracts/Refusals/RefusalCatalog.cs` (`AboveClearanceLimit`). Tests `ClearanceLimitTest`, `MountClearanceWatchTest`, `TelescopeClearanceSlewTest`, `MeridianFlipExecutorTest`, `RefusalHandlerTest`; client `lib/services/refusal.dart`, `lib/state/settings/safety_policies_state.dart`.

**Related:** #1589, #2044, #2073, #2110, #2111, ADR 0022

---

## 2026-11-21 — Polar Align refuses an unset site, an alt-az mount and a mount that cannot turn RA by rate: `polar-align-site-not-set`, `polar-align-alt-az-mount`, `polar-align-cannot-move-axis` (#2083, ADR 0022)

*(Removed: see the 2026-11-24 "timed RA turns" entry at the end of this log. Nothing in this entry is live.)*

**Endpoint(s) or area:** `GET /api/v1/equipment/polaralign/preflight` fills three rows that read `unknown` before: `site_longitude_lst`, `mount_type` and `can_move_axis`. It no longer lists the five rows that waited for #2065: `motionsafety`, `pier_side`, `pose_envelope`, `start_cw_angle` and `turn_step`. New Refusal causes (409, no parameters) at `POST /polaralign/start`, `GET /polaralign/start-plan` and the adjust screen's Check: `polar-align-site-not-set`, `polar-align-alt-az-mount`, `polar-align-cannot-move-axis` (the twenty-seventh, twenty-eighth and twenty-ninth causes of the `RefusalReason` enum, after `above-clearance-limit`).

**Decision:** `site_longitude_lst` fails (`polar-align-site-not-set`) when the site's longitude is not a finite number within ±180°, when the site sits at latitude 0° and longitude 0° (a site never set), or, with a mount connected, when the local sidereal time the daemon works out from the site's longitude is not finite; it is `unknown` while no mount is connected and the longitude is fine. `mount_type` fails (`polar-align-alt-az-mount`) when the mount reports ASCOM `AlignmentMode` altAz, for every start (a hand turn has no RA axis to turn either); German equatorial and polar (fork) mounts pass; a mount that does not report its type is `unknown` and is not refused. `can_move_axis` fails (`polar-align-cannot-move-axis`) when the mount reports `CanMoveAxis(Primary)` false, for a motor start; a hand-turn start (`hand_turn: true`), which sends no motor move, gets a `warn`; an unknown answer is `unknown`. Both mount reads are taken once per connection with the capabilities. The list keeps its order, so these refuse after `start_pointing`. Fork mounts are allowed like any other equatorial mount, with nothing to turn on; the pose envelope, pier side, the motion budget and the site-longitude comparison with the mount stay out (Joey, NINA parity, 2026-11-21). #2065 is closed, so its five placeholder rows, which always read `unknown`, are removed from the list rather than kept for a change that will not come; the list is now twelve rows. Not breaking: the app shows the rows it gets, by id, and acts only on `clearance_confirmed`, `start_pointing` and `mount_clock_or_site`, so an older app shows the shorter list. `planned.start_cw_angle_deg` and `planned.min_altitude_deg` stay in the DTO and are always null. No row's `detail` names a later issue any more: the mount clock row no longer says the site longitude is compared later, and the Polar Aligner row with its motors on reads `ok` (its Stop is verified and its turns capped, #2069).

**Reasoning:** #2083: Polar Align steers by the hour angle, which needs a real site longitude and sidereal time; on an alt-az mount `MoveAxis(Primary)` turns azimuth, not RA; and a mount with no rate motion on RA cannot make the motor turns. Refusing before any motion is NINA's behaviour and costs nothing on a supported rig.

**Spec ref:** `Services/PolarAlignPreflightEvaluator.cs` (`EvaluateLongitudeAndLst`, `EvaluateMountType`, `EvaluateCanMoveAxis`), `Services/PolarAlignService.Preflight.cs`, `Services/IMountMotionControl.cs` (`MountAlignmentMode`, `CanMovePrimaryAxis`), `Services/TelescopeService.cs` (`ReadCanMovePrimaryAxis`), `Contracts/Refusals/RefusalCatalog.cs`, `openapi.yaml` (`RefusalReason`).

**Related:** #2083, #2068, #2048, ADR 0022; tests `PolarAlignPreflightEvaluatorTest` (`A_site_without_a_longitude_or_sidereal_time_or_at_0_0_refuses`, `An_alt_az_mount_refuses_and_an_equatorial_one_passes`, `A_mount_that_cannot_move_its_RA_axis_refuses` (renamed by #2170)), `PolarAlignServiceTest` (`Start_refuses_an_alt_az_mount_and_nothing_moves`, `Start_refuses_a_mount_that_cannot_move_its_RA_axis_and_nothing_moves`), `TelescopeRestGotoTrackingTest.CanMoveAxis_primary_is_read_once_at_connect`.

---

## 2026-11-21 — Polar Align's East/West setting and a saved RA motor direction: `polar_align.east_direction`, `polar_align_motor_direction`, `direction_test_deg`, `turn_wrong_way` (#2081)

*(Superseded in part by the 2026-11-24 "timed RA turns" entry at the end of this log: the saved RA motor direction (`polar_align_motor_direction`, its two endpoints, `direction_test_deg`, `direction_test`, `turn_wrong_way`, `polar-align-already-running`) is removed. `polar_align.east_direction` stands, and is the way every run turns.)*

**Endpoint(s) or area:** `GET`/`PUT /api/v1/profile/polar-align` (`PolarAlignSettingsDto`) gains `east_direction` (boolean or null, default null). `GET /api/v1/equipment/polaralign/start-plan` (`PolarAlignStartPlanDto`) gains `direction_test_deg` (number, 0.5 or 0, default 0); `POST /api/v1/equipment/polaralign/start` (`PolarAlignStartRequestDto`) gains `direction_test` (boolean, default false). New `GET /api/v1/equipment/polaralign/motor-direction` (`PolarAlignMotorDirectionStateDto { saved: PolarAlignMotorDirectionDto | null, matches_connected_mount: bool | null }`, where `PolarAlignMotorDirectionDto { sign: 1 | -1, driver_info, driver_version, tested_utc }`) and `POST /api/v1/equipment/polaralign/motor-direction/retest` (204, no body; 409 `polar-align-already-running` while a run is going). New daemon-owned profile section `polar_align_motor_direction` (null until tested; stripped from a share). `polar_align.error` gains the reason `turn_wrong_way`.

**Decision:** a run that starts a new sweep origin (#2089) turns RA the way `east_direction` says: true east (the RA reading rises), false west, null by the site's hemisphere (east in the north, west in the south). It is never read from the mount's hour angle (`AwayFromMeridianSign` is removed). A later start of the session keeps turning back toward the origin, whatever the setting says, so repeated Starts never walk the mount one way (Joey, 2026-11-21). The confirm step's dialog, which names the direction and the turns, is the "shown before motion"; the Start card shows no extra line. The run's motor turns the way the plan says: when no saved `polar_align_motor_direction` is for the mount's driver (#2167: the mount's identity, `DriverInfo` and `DriverVersion`, see the entry below), the plan has `direction_test_deg` 0.5, and a motor run first turns the RA axis that far at the slow rate through `MoveAxisUntilAsync` (two steady readings first, the matched rates, the 2 s stall, the time bound, the Dec and pier-side checks, the arrival check), with a rate that assumes positive = east, and saves `sign` from the way the reading went. A motor start whose confirmation does not echo the plan's test (`direction_test` true exactly when `direction_test_deg` > 0) is refused `polar-align-unconfirmed`. The test counts toward the sweep limit: the plan adds it to the farthest point a continued start reaches, and the run checks both ways before the motor runs. The mid-move reversal is removed: a turn whose reading goes more than 0.5° the other way from the run's sign stops the motor and fails the run (`turn_wrong_way`, distinct from the Polar Aligner's `wrong_direction`); no Polar Align path restarts a motor in the opposite direction. `POST …/motor-direction/retest` forgets the saved test, so the next start tests again; while a run is going it is refused with `polar-align-already-running` (the run's own test could save a sign right after the forget), and the app's **Test direction again** is off then. The test's sign is saved only while the profile the run was planned under is still active (`IProfileRepository.ActiveId`): a profile switch during the test swaps the store, so the sign is saved to neither profile, and the run still turns with it. The key is an identity key against the value saved from the same mount, not a branch on a brand or model (ADR 0003 rule 2).

**Reasoning:** #2081 rows 4 and 5. The hour-angle model behind the old direction used LST from the profile's longitude and the mount's RA: a wrong mount clock (#2071) or a false zero (#2070) made the choice arbitrary, and with no longitude it was always east. A reversal trusted the reading's sign, so on a mount with a wrong reading (counterweight up, a bad sync) it could turn the motor toward the limit and call it the right way. ASCOM leaves the sign of a positive MoveAxis rate to the driver (AlpacaBridge #2424); the saved, per-driver test keeps the shown direction true whichever way a driver turns, and an AlpacaBridge upgrade that changes the sign is tested again.

**Spec ref:** `Contracts/ProfileDtos.cs` (`PolarAlignSettingsDto.EastDirection`, `PolarAlignEastDirection`, `PolarAlignMotorDirectionDto`, `PolarAlignMotorDirectionStateDto`), `Contracts/EquipmentDtos.cs`, `Contracts/ProfileSnapshotDto.cs`, `Services/ProfileSections.cs`, `Services/PolarAlignService.MotorDirection.cs`, `Services/PolarAlignService.SweepOrigin.cs` (`PlanSweep`), `Services/PolarAlignService.cs` (`PlanStartAsync`, `ThrowIfNotConfirmed`), `Services/PolarAlignService.Stages.cs` (`MoveAxisUntilAsync`), `Endpoints/EquipmentEndpoints.cs`; client `lib/screens/settings/panels/imaging_polar_panel.dart`, `lib/widgets/imaging/polar_start_confirm.dart`, `lib/state/polar_align/polar_align_motor_direction_state.dart`, `lib/util/polar_align_error_text.dart`. PORT_PLAYBOOK §45.11.

**Related:** #2081, #2048, #2089, #2067, #2070, #2071, AlpacaBridge #2424, ADR 0012; tests `PolarAlignServiceTest.MotorDirection.cs`, `PolarAlignServiceTest` (`A_motor_that_runs_the_other_way_from_its_saved_direction_fails_and_is_never_reversed`).

---

## 2026-11-21 — #2170 removed: Polar Align's hand-turn mode (`hand_turn`, `hand_turn_available`, `hand_turn_wait`, `polar_align.hand_turn`, `polar-align-clutch-turned`)

**Endpoint(s) or area:** #2170 removed, from `POST /api/v1/equipment/polaralign/start`: the `hand_turn` body field. From `GET /api/v1/equipment/polaralign/start-plan` and `GET /api/v1/equipment/polaralign/preflight`: the `hand_turn` query (#2129). From `PolarAlignStartPlanDto`: `hand_turn_available`. From `GET /api/v1/equipment/polaralign/status`: `hand_turn` and `hand_turn_wait` (`PolarAlignHandTurnDto` is gone). From `polar_align.started`: `hand_turn`. The WebSocket event `polar_align.hand_turn`, the run failure reason `hand_turn_too_far`, and the Refusal cause `polar-align-clutch-turned` are removed too, with the mount's `SyncEpoch` that only that refusal read.

**Decision:** Polar Align always turns RA with the mount's motor (Joey, 2026-11-21: "We do not want a manual mode, that is a terrible idea. Ara is about automation."). The pre-flight list has no hand-turn exceptions any more: an unconfirmed clearance fails every start, and `can_move_axis` false fails it with `polar-align-cannot-move-axis`, whose detail no longer suggests turning by hand; the Polar Aligner row reads the profile's `polar_aligner_auto` alone. Since no hand-turn run can see a clutch turn, the clutch refusal had nothing left to guard. A start body or query that still carries the old `hand_turn` is read as the routes read any unknown name (ignored), so it is the same motor start, with the same pre-flight list and confirmation: an app that offered the mode only behind `hand_turn_available`, which this daemon no longer sends, never sends it. `polar-align-already-running` stays for `POST …/motor-direction/retest` while a run is going; a second Start while a run is active is a no-op accept again. This supersedes the hand-turn parts of the #2083 hand-turn entry, the #2067/#2081/#2083 turn-guard entry, the #2068 pre-flight entry, the #2083 site/mount-type entry and the #2081 East/West entry above.

**Reasoning:** Ara is built for guiding with a computer-controlled equatorial mount and does not support star trackers (Joey on #2170), so no mount Ara supports needs a manual mode. A manual path also doubled the safety surface (clearance warnings, clutch tracking, sync counting) for a case Ara does not support.

**Spec ref:** `Endpoints/EquipmentEndpoints.cs` (`MapPolarAlign`, `StartConfirmation`), `Contracts/EquipmentDtos.cs`, `Services/PolarAlignPreflightEvaluator.cs` (`EvaluateCanMoveAxis`), `Services/PolarAlignService.cs`, `Contracts/Refusals/RefusalCatalog.cs`, `Contracts/WsEvents/WsEventCatalog.cs`; client `services/polar_align_api.dart`, `widgets/imaging/polar_start_confirm.dart`.

**Related:** #2170, #2083, #2121, #2129, #2160, ADR 0022, ADR 0014; tests `EquipmentEndpointsPolarAlignHttpTest` (`A_start_body_with_the_removed_hand_turn_field_is_a_motor_start`, `Preflight_ignores_the_removed_hand_turn_query`, `Start_plan_ignores_the_removed_hand_turn_query`), `PolarAlignPreflightEvaluatorTest.A_mount_that_cannot_move_its_RA_axis_refuses`.

---

## 2026-11-22 — The guiding PA residual leaves out settles and Dec backlash: `settle_begin`, `dec_pulses_unanswered` (#2072)

**Endpoint(s) or area:** `guider.event` gains the kind `settle_begin` (no fields). `PaResidualDto` (`guider.pa_residual`, `runtime.pa_residual`, `GET …/guider/pa-residuals`) gains `dec_pulses_unanswered` (bool, always sent; false while measuring, when unavailable, and on a row stored before it; stored as `pa_residuals.dec_pulses_unanswered`). Since #2103 `above_align` is stored too (`pa_residuals.above_align`, nullable), so a listed row carries the daemon's verdict; null with no Polar Align result to compare, on Dec backlash, and on a row stored before the column, where the client applies its copy of the rule.

**Decision:** a settle the guider reports (`settle_begin`, `settling`, `dithered`) holds frames back until `settle_done`, across a guiding start. After a Dec pulse reversal (three pulses in a row against the direction before) frames are held back until DECRaw reaches the side the new pulses push to, at most 60 s. When at least 80 % of the Dec pulse time goes one way and the star's offset on the far side grows by 0.1 px or more from the first half of the frames to the second, the result is `dec_pulses_unanswered` true, `reliable` false and `above_align` null. The client words it as Dec backlash ("PA ≥ x · backlash"); a payload without the key (an older daemon) reads as before and shows "noisy".

**Spec ref:** `Services/PaResidualTracker.cs`, `Services/PaResidualEstimator.cs`, `Services/GuiderService.PaResidual.cs`, `Services/SqlitePaResidualLog.cs`, `Contracts/EquipmentDtos.cs`; client `lib/models/pa_residual.dart`, `lib/widgets/imaging/guiding_strip.dart`, `lib/widgets/imaging/polar_error_rating.dart`.

**Related:** #2072, #1311, #1731; rig night 2026-11-22.

---

## 2026-11-21 — The saved RA motor direction is keyed to the mount's identity: `polar_align_motor_direction` gains `mount_key` (#2167)

*(Removed: see the 2026-11-24 "timed RA turns" entry at the end of this log. Nothing in this entry is live.)*

**Endpoint(s) or area:** `PolarAlignMotorDirectionDto` (profile section `polar_align_motor_direction`, and `saved` in `GET /api/v1/equipment/polaralign/motor-direction`) is `{ sign: 1 | -1, mount_key, driver_info, driver_version, tested_utc }`: `mount_key` (string, required) is new. A test saved before this change (no `mount_key`) is sent as `saved: null`. `TelescopeInfo.DriverInfo` and `TelescopeInfo.DriverVersion` are now read from the mount once per connect.

**Decision:** the saved direction stands for a mount whose key equals `mount_key` and whose driver reports `driver_info` and `driver_version` now (all compared exactly). The key is the identity `mount_clearance` uses (#2129, `PolarAlignPreflightEvaluator.MountKey`): the Alpaca UniqueID, else the mount's name, else `unidentified-mount`. `driver_info` and `driver_version` are the driver's `DriverInfo` and `DriverVersion`, read with the capabilities once per connect (`TelescopeService.ReadDriverInfo`, `ReadDriverVersion`), each empty when the driver reports none or the read fails, so another driver or a new version still tests again and a driver with neither is keyed by the mount alone. The driver's name is in the key because an AlpacaBridge device edited to another vendor driver keeps its UniqueID and the bridge's version. With no mount connected the key is blank (never `unidentified-mount`): no saved entry stands for it and the test saves nothing under it. A saved entry with a blank `mount_key` stands for no mount: an entry saved before this change (keyed on `driver_info` and `driver_version`, both blank) reads back with no `mount_key`, and the next start tests again. The test's log lines (4650, 4651) name the mount and, when reported, its driver's name and version (`<mount>, driver <name> <version>`), never a blank pair. Settings › Imaging › Polar align › RA motor direction shows the same identity. The app's reader is strict: a `saved` object without a string `mount_key`, `driver_info` or `driver_version` fails the read.

**Reasoning:** #2167, rig night 2026-11-21 (iOptron HAE29C over AlpacaBridge 6.0.0~beta2): the run logged `saved for the driver '""' ""`. The driver was not at fault: the daemon never read `DriverInfo` or `DriverVersion` (`TelescopeService.GetInfo` left both at their defaults), so every mount shared one blank key. The mount identity already exists for the clearance; reusing it keeps one notion of "this mount" per profile.

**Spec ref:** `Contracts/ProfileDtos.cs` (`PolarAlignMotorDirectionDto.IsFor`), `Services/PolarAlignService.MotorDirection.cs` (`MountDriverKey`, `MountDriverOf`), `Services/TelescopeService.cs` (`ReadDriverInfo`, `ReadDriverVersion`), `Services/TelescopeService.Mediator.cs` (`GetInfo`), `Services/DeviceAdapters.Telescope.cs`, `Services/ProfileSections.cs`, `openapi.yaml` (`PolarAlignMotorDirectionDto`); client `lib/models/polar_align.dart`, `lib/screens/settings/panels/imaging_polar_panel.dart`.

**Related:** #2167, #2081, #2129, #2157, ADR 0003; tests `PolarAlignServiceTest` (`A_direction_saved_on_the_blank_driver_key_is_tested_again_and_saved_for_the_mounts_identity`, `A_mount_whose_driver_reports_no_version_is_keyed_by_its_name_alone_and_tested_once`, `A_saved_direction_with_a_blank_mount_key_stands_for_no_mount`, `A_direction_saved_for_another_driver_behind_the_same_Alpaca_device_is_tested_again`, `With_no_mount_connected_the_key_is_blank_and_no_saved_direction_stands_for_it`), `TelescopeRestGotoTrackingTest` (`GetInfo_reports_the_driver_version_read_once_at_connect`, `GetInfo_reports_the_driver_name_read_once_at_connect`).

---

## 2026-11-21 — Polar Align's clearance is confirmed for a reach: `confirmed_reach_deg`, `planned.reach_deg`, `polar-align-clearance-not-confirmed` carries `reach_deg` (#2165)

*(Removed: see the 2026-11-24 "timed RA turns" entry at the end of this log. Nothing in this entry is live.)*

**Endpoint(s) or area:** `GET`/`PUT /api/v1/profile/polar-align` (`PolarAlignSettingsDto.mount_clearance`): each entry (`PolarAlignMountClearanceDto`) is now `{ confirmed_reach_deg }` (number, required); `max_cw_angle_deg`, `clearance_confirmed` and `confirmed_max_cw_angle_deg` are removed. `GET /api/v1/equipment/polaralign/preflight` (`PolarAlignPreflightPlannedDto`): `max_cw_angle_deg` is replaced by `reach_deg` (number). The `polar-align-clearance-not-confirmed` Refusal (409, at `POST /polaralign/start`, `GET /polaralign/start-plan` and the adjust screen's Check) carries `reach_deg` instead of `max_cw_angle_deg`. No refusal cause is added or moved (ADR 0022).

**Decision:** a run's reach is how far its motor turns RA each way: the plan's `max_sweep_deg` plus its `direction_test_deg` (0.5° when no RA motor direction is saved for the mount's driver, #2081), for the stage the list or the start is for. When the plan cannot be made, the reach is the stage's two turns plus the test the daemon owes. The connected mount's `clearance_confirmed` check passes when its entry's `confirmed_reach_deg` is at least the reach; a bigger reach fails it, and the row's detail always names the reach ("turns this mount up to N° each way"). A PUT entry whose `confirmed_reach_deg` is not a number above 0 and at most 360 is a 400. An entry read without a usable reach (the old slider format) is dropped by the clamp on every read and write, so that mount is asked again; there is no migration. Take back removes the mount's entry. The daemon's own sweep limit (#2089, `sweep_limit_deg`) is unchanged and has no user-set number. The app's clearance dialog asks the one question with the plan's `reach_deg` and saves it as the mount's `confirmed_reach_deg`. The `POST /api/v1/equipment/polaralign/start` summary in `openapi.yaml` is now only what the route does ("Start one polar-align measurement; RA always turns with the mount's motor."); the fields #2170 removed from it are listed in the #2170 entry above, not in the summary.

**Reasoning:** #2165 (Joey, 2026-11-21): "no one is going to know the degrees". A counterweight angle measured with the hand controller was a number users could not supply, and it did not bound anything the run did. The distance the run turns is what the user can judge by looking, and confirming it per reach means a larger turn size cannot ride on a smaller run's confirmation.

**Spec ref:** `Contracts/ProfileDtos.cs` (`PolarAlignMountClearanceDto`), `Contracts/EquipmentDtos.cs` (`PolarAlignPreflightPlannedDto.ReachDeg`), `Contracts/Refusals/RefusalCatalog.cs`, `Services/PolarAlignPreflightEvaluator.cs`, `Services/PolarAlignService.Preflight.cs`, `Services/PolarAlignSettingsClamp.cs` (`IsReach`, `ReachCovered`), `Endpoints/ProfileEndpoints.cs` (`InvalidConfirmedClearance`), `openapi.yaml`.

**Related:** #2165, #2068, #2081, #2089, ADR 0022; tests `PolarAlignPreflightEvaluatorTest` (`A_confirmed_reach_covers_a_smaller_or_equal_run_and_a_bigger_one_asks_again`, `Without_a_plan_the_reach_is_the_stage_turns_plus_the_owed_direction_test`), `PolarAlignServiceTest` (`A_bigger_turn_size_after_the_confirmation_refuses_a_motor_start_and_nothing_moves`), `ProfilePolarAlignEndpointTest` (`A_confirmed_reach_that_is_not_a_positive_number_up_to_360_is_400_and_not_stored`, `An_old_slider_format_clearance_entry_is_dropped_and_asked_again`).

---

## 2026-11-21 — Polar Align's Move to start position: `POST /polaralign/move-to-start`, the pre-flight list's `move_to_start`, `polar-align-run-active`, `polar-align-cannot-move-dec`, `polar-align-move-to-start-not-needed`, `polar-align-move-not-confirmed` (#2166, ADR 0022)

*(Removed: see the 2026-11-24 entry at the end of this log. Nothing in this entry is live.)*

**Endpoint(s) or area:** New `POST /api/v1/equipment/polaralign/move-to-start` with body `PolarAlignMoveToStartRequestDto { confirmed: bool (default false), target_off_pole_deg: number | null, reach_deg: number | null }`: 200 with `PolarAlignMoveToStartResultDto { outcome: arrived | stopped | failed, reason: string | null, message: string | null, preflight: PolarAlignPreflightDto }` once it moved; a 409 problem before anything moves. `GET /api/v1/equipment/polaralign/preflight` (`PolarAlignPreflightDto`) gains the required key `move_to_start` (`PolarAlignMoveToStartOfferDto { blocked_by: string | null, target_off_pole_deg: number, reach_deg: number }`, or null; always sent, and a client reads a list without it as malformed). New Refusal causes (409, no parameters), appended after `polar-align-cannot-move-axis` as the thirtieth, thirty-first, thirty-second and thirty-third causes of the `RefusalReason` enum: `polar-align-run-active`, `polar-align-cannot-move-dec`, `polar-align-move-to-start-not-needed`, `polar-align-move-not-confirmed`. The move also refuses with existing causes: `polar-align-mount-parked`, `mount-position-unverified`, `polar-align-clearance-not-confirmed` (its `reach_deg` is the move's), `polar-align-alt-az-mount`, `polar-align-mount-busy`, `polar-align-site-not-set`, `polar-align-pointing-unknown`, `polar-align-pose-ambiguous`. `IMountMotionControl` gains `CanMoveSecondaryAxis` (CanMoveAxis(Secondary), read once per connection with the capabilities).

**Decision:** `move_to_start` is non-null only when the `start_pointing` check fails with `polar-align-on-axis` and the scope is within 3° of the site's own pole (the pole the POST moves from; near the other pole, below the horizon, the list has no offer and the POST refuses `polar-align-move-to-start-not-needed`). A `POST /polaralign/start` (any stage, Check too) or `GET /polaralign/start-plan` while the move runs is refused at once with `polar-align-run-active`; it never waits for the move to end. `blocked_by` is null when the move may be asked for, else the first of `mount_parked`, `site_latitude`, `pose_unverified`, `clearance_not_confirmed` (the mount's confirmed reach does not cover `reach_deg`, 4.5°: the 4° target plus the 0.5° a start next to the pole may leave it by, onto the other side (#2189; was 4.3°, the 4° target plus the 0.3° probe)), `alt_az_mount`, `cannot_move_dec` (CanMoveAxis(Secondary) false; unknown does not block). The POST refuses on the same: a run going or a run's exit still stopping the mount (`polar-align-run-active`), then the list's offer (not connected, another start-pointing failure with its own cause, no failure at all or a pointing not within 3° of the site's own pole `polar-align-move-to-start-not-needed`, or the blocking cause), then another motion owner (`polar-align-mount-busy`), then the user's confirmation: a request with no body, `confirmed: false`, a number missing, or a `target_off_pole_deg` or `reach_deg` that is not the offer's now (within 1e-6) is `polar-align-move-not-confirmed`, with nothing moved (ADR 0024 rules 1 and 14, as Start's `polar-align-unconfirmed`). The move is a Polar Align run of its own generation under the motion owner: tracking on, then a 0.3° MoveAxis(Secondary) probe at a positive rate *(2026-11-23, #2166 rig check run C: skipped when a Dec direction saved for this mount and driver stands, profile section `polar_align_dec_motor_direction` (`toward_pole_sign`: the sign of a rate that moved toward the pole, and `pier_side`, the side it was learned on: it stands for that side only, since a driver may map the Dec rate to the axis or to the sky), which the move then takes straight off the pole and forgets on `turn_wrong_way`; from within 0.8° of the pole the saved direction first moves 0.3° and waits as below, and a first leg that did not end 0.15° farther from the pole fails `turn_wrong_way` there and forgets it; a probe's lesson is saved when its move arrives; `POST /polaralign/motor-direction/retest` forgets it with the RA direction. A probe or leg that starts within 0.8° of the pole is read only once the pier side and RA reading have stood still for 10 s (at most 30 s, else `turn_mismatch`): the HAE29C showed a crossing ~6 s late. 2026-11-23 rig check: AlpacaBridge iOptron's Dec rate is sky-relative (positive is north on either side), so at the pole either sign moves away onto the side the mount picks; a start within 0.5° of the pole first leaves it (the start's distance plus 0.7° of Dec path, ending at least 0.5° off, no wrong-way, over-the-pole or pier-side judgement), and after the wait the reported side is the start's; a probe from there cannot cross the pole)*; a probe that took Dec toward the site's pole has stopped and settled, and a new move goes the other way (never a mid-move reversal); the second move runs until the scope is 4° from the pole (sign from the site latitude). Each move has the RA turn's guards: two steady readings first, the rates the mount offers at or below 3°/s and 1°/s (a mount whose Dec rates make the probe's and the move's time bounds add up to more than 5 min fails `slew_failed` before anything moves, so the client's 10 min wait always outlasts the move), a fresh reading every 250 ms, a 2 s stall (`slew_stalled`), twice the planned time plus 2 s (`slew_timeout`), a stop from outside (`slew_aborted_externally`), a jumped reading, a pier-side change (`pier_changed`), an RA reading that moves more than 0.1° on the sky (`ra_moved`, the mirror of `dec_moved`: its moves reading to reading summed as ΔRA × cos Dec, in the mount's own frame and in JNOW, and only a move in both counts, so a J2000 mount's precession and a pointing model's 1/cos Dec spread near the pole do not), a wrong-way move (`turn_wrong_way`), MoveAxis 0 on every exit, the settle on fresh readings. Within 1° of the pole an RA reading that flips by 12 h is the Dec axis going over the pole: during the leg that leaves the pole (a start within 0.5° of it, #2189) any side is right and nothing is judged; from the start's side on, a probe that reads as having crossed fails `pier_changed` (from at least 0.5° off a 0.3° probe cannot cross); a Dec read past ±90° during the move is folded back over the pole. It must end 2–5° from the pole on the start's side: the side the mount reported when the move began, or, for a start within 0.5° of the pole, the side it reported after the leg that left the pole (`turn_mismatch`, or `pier_changed` when it ends over the pole). The exit is a run's: the confirmed stop unless Emergency Stop, a park or Find Home took the mount; an arrived move hands back the tracking it found, any other end turns tracking off. `POST /polaralign/stop` ends it (the stop round goes out at once), and a request whose client goes away stops it too. `polar_align.state` is not changed by the move; a Stop during it ends in `stopped`, as a Stop with no run does.

**Reasoning:** #2166 (Joey on the rig night of 2026-11-21: "that is the job of Polar Align, not the user"). Polar Align never slews or homes by itself (#2089), so the move is the opt-in: nothing moves before the user's tap and the motion confirm. The daemon checks that confirm, as it checks Start's, so another client or a bare `curl` cannot move the Dec motor; the echoed numbers refuse a confirm of an offer that has changed since. Its own cause, not `polar-align-unconfirmed`, because the app words that one as "start it again and confirm". A Dec-only move keeps the RA axis, and so the counterweights, where they are; the probe is there because ASCOM leaves a MoveAxis rate's sign to the driver.

**Spec ref:** `Contracts/EquipmentDtos.cs` (`PolarAlignMoveToStartRequestDto`, `PolarAlignMoveToStartConfirmation`, `PolarAlignMoveToStartOfferDto`, `PolarAlignMoveToStartBlocks`, `PolarAlignMoveToStartResultDto`, `PolarAlignMoveToStartOutcomes`), `Contracts/Refusals/RefusalCatalog.cs`, `Services/PolarAlignPreflightEvaluator.cs` (`EvaluateMoveToStart`), `Services/PolarAlignService.MoveToStart.cs`, `Services/IMountMotionControl.cs`, `Services/TelescopeService.cs`, `Endpoints/EquipmentEndpoints.cs`, `openapi.yaml`; client `lib/widgets/imaging/polar_preflight_checklist.dart`, `lib/widgets/imaging/polar_start_confirm.dart` (`PolarMoveToStartConfirmDialog`), `lib/services/polar_align_api.dart`.

**Related:** #2166, #2089, #2067, #2066, #2048, ADR 0022; tests `PolarAlignServiceTest.MoveToStart.cs`, `polar_preflight_checklist_test.dart`.

## 2026-11-21 — #1895 `GuiderStateDto.calibration_target_px`: how far each calibration leg has to go

**Endpoint(s) or area:** `GET /api/v1/equipment/guider` (`runtime`): `GuiderStateDto` gains the optional `calibration_target_px` (number, nullable, default null). No WebSocket event changes.

**Decision:** while `state` is `calibrating`, the distance in guide-camera pixels the guider is configured to move on each leg, so a client reads "11.9 of 25 px". Null outside `calibrating`, when the guider reports no `calibration_distance`, or when the read fails. The daemon reads it once per calibration run (at `StartCalibration`, or at the first step when it connected mid-run) through the guider's `get_profile_setup`, best-effort and silent (no inbox error), keeps it with the leg fields and clears it where they are cleared (`CalibrationComplete`, `CalibrationFailed`, loop or guiding stopped, a dropped link). The state read stays an in-memory snapshot. Every leg of a run carries the same target; nothing identifies a backlash-clearing leg. Ara sets no calibration distance. An older client ignores the field; a newer client against an older daemon reads null and shows today's "11.9 px".

**Reasoning:** #1875 asked for "West step 3 · 11.9 of 25 px"; #1884 shipped the moved distance without the target because the daemon did not send it. The guider's JSON-RPC document lists `calibration_distance` among the `get_profile_setup` result fields.

**Spec ref:** `Contracts/EquipmentDtos.cs` (`GuiderStateDto`), `Services/GuiderService.cs` (`GetAsync`), `Equipment/MyGuider/PHD2/PHD2Guider.cs` (`ReadCalibrationTargetAsync`), `Equipment/MyGuider/PHD2/PHD2Guider.LiveView.cs` (`ReadProfileSetupAsync`). Tests `GuiderFakeIntegrationTest`; client `models/guider_status_test`. `openapi.yaml` does not list `GuiderStateDto`, so it does not change.

**Related:** #1895, #1875, #1884, ADR 0009 (rule 1), 0014, 0020

## 2026-11-22 — An unverified mount position: Home is allowed on every mount that can find Home; after an unconfirmed stop a Home seen to run that ends at Home clears it, after a power loss or a jump the user confirms Home by eye; a jump needs two readings (#2173)

**Endpoint(s) or area:** `POST /api/v1/equipment/telescope/home`; the telescope runtime's `position_unverified` / `position_unverified_reason`; the `mount-position-unverified` refusal's `detail`. No schema change: `openapi.yaml` is unchanged.

**Decision:** amends the 2026-11-19 #2070 entry. While the position is unverified, `POST /home` is no longer refused on any mount whose Alpaca `CanFindHome` is true (read fresh for the request), as NINA allows Find Home at any time; no brand, model or driver name is looked at (ADR 0003 rule 2). It answers 202 as for a trusted mount (the Polar Align and motion-owner refusals are unchanged), and the `detail` of the other refusals names Home as the way out. On a mount whose `CanFindHome` is false it stays refused with `mount-position-unverified`, and the `detail` names the hand controller's search, then `confirm-home`; a `CanFindHome` read that fails or times out falls back to the connect's capability read. What an allowed Home can clear depends on the reason. Ara cannot tell a home-sensor search from a Home that drives to where the mount's own position model says Home is, so a completed Home clears the flag by itself only for `stop_unconfirmed` (the mount kept its model; only Ara did not see it stop). For `at_home_on_connect`, `pose_jump_on_reconnect`, `at_home_without_command`, `pose_jump_in_session` and any other stored reason, the model itself may be wrong (a power loss, a reset, a slipped clutch, a jump), so the flag stays after the Home until `confirm-home`, and the `detail` says to confirm by eye after Home that the mount is really at Home. A reading that would set one of those reasons replaces `stop_unconfirmed` (a power cycle after an unconfirmed stop). For `stop_unconfirmed` the daemon watches the mount after the Home. Since the last poll it could not read, it must see one poll with AtHome false and a real Dec (not the (0, 0) placeholder) and one with Slewing true or a Dec change over 2°. It then needs two polls in a row at Home and not slewing. When all of that holds, it trusts the position again with no `confirm-home`, persists that, and the next runtime read says `position_unverified: false`. A failed AtHome read is never "away from Home", and any poll the mount does not answer wipes what was seen before it: the mount may have lost power and woken at a false zero. A Home that never leaves Home, a stop after the Home, a reconnect, or 5 minutes without reaching Home clear nothing. GoTo, Park, polar alignment, the sequencer's Find Home and the flip stay refused. The detection changes too. A verdict (`at_home_on_connect`, `pose_jump_on_reconnect`, `at_home_without_command`, `pose_jump_in_session`) is taken only when a second reading at least 2 s after the first agrees with it. While one waits, a guard answers `not_read_yet`, after waiting up to 6 s for the next readings to settle it. An Ara command or move in that window does not wash it out: the next still reading confirms it, calls it an outlier when the mount is back at the pose before it, or flags it when the mount is anywhere else. An exact (0, 0) reading is no reading, in the refresh tick and in the guard's own read. A Dec past ±90° is folded over the pole before any compare. An Ara GoTo, park or Home explains every change while its call or arrival wait runs; a REST park or model Home is held until the mount reports AtPark or AtHome or answers that it is not slewing (that answer counts only after one slewing answer, or 10 s after the call; 5 minutes at most), and the 30 s window counts from its end. A Dec that lands within 2° of the last Ara GoTo's target is never a jump, unless that GoTo failed, was dropped or did not arrive.

**Reasoning:** rig night 2026-11-21 (#2173): one bad read about 5 minutes after an AlpacaBridge restart, and a resume's re-center slew from Home (Dec +90°) to Merope (Dec 24°), each marked the mount unverified for the rest of the night; Home (the way out) was refused; and after the mount's own home search ended at Home (Dec +90.71°) Ara still asked for an eye check ("If we drove it home, shouldn't it say: yes, I am home?"). NINA allows Find Home at any time, and NINA's behaviour is the default. "Seen to run" alone does not keep a false zero untrusted: after a pad nudge off the false zero, a Home that drives by the mount's model slews back to the false zero, is seen to run and lands at Home. No brand-neutral rule tells that from a sensor search (ADR 0003 rule 2), so the reason decides: only a reason that leaves the mount's model intact is cleared by a Home alone, and Joey's ask on #2173 (no eye check after a completed home search) holds for that reason only. A later AlpacaBridge capability that says a mount's Find Home is a sensor search could lift the eye check for the others. Park stays refused even when reads are consistent: a false zero reads perfectly consistently, and a park drives by that model.

**Spec ref:** `Services/MountPoseTrust.cs`, `Services/TelescopeService.PoseTrust.cs` (`TrustPoseAfterHomeSearchAsync`, `ReadCanFindHomeBestEffort`, `HoldPoseMoveUntilSettledAsync`, `PositionUnverifiedDetail`), `Services/TelescopeService.cs` (`FindHomeAfterGuidingStoppedAsync`, `DispatchSlew`, `ParkAfterGuidingStoppedAsync`), `Services/TelescopeService.Mediator.cs` (`RunMountOpAsync`), `Services/PolarAlignPreflightEvaluator.cs`.

**Related:** #2173, #2070, #190, ADR 0024 rule 4, open-astro/AlpacaBridge#2420, open-astro/AlpacaBridge#2472; tests `MountPoseTrustTest`, `TelescopePositionUnverifiedTest`, `equipment_mount_panel_test.dart`, `simple_mount_by_hand_test.dart`, `simple_mount_window_test.dart`.

## 2026-11-22 — A mount whose driver says its Find Home is a home-sensor search: a completed Home trusts an unverified position for every reason (#2173)

**Endpoint(s) or area:** `TelescopeCapabilitiesDto.home_is_sensor_search` (bool, default false); `POST /api/v1/equipment/telescope/home`; the `mount-position-unverified` refusal: its `detail` and a new required extension `home_is_sensor_search` (bool, sent on every such refusal); the Polar Align pre-flight `pose_verified` row's `detail`. `openapi.yaml` is unchanged: it carries neither the telescope capabilities nor the refusals' extensions (the `RefusalReason` enum is unchanged).

**Decision:** amends the 2026-11-22 #2173 entry above. Once per connect, with the other capability reads, the daemon reads the custom Alpaca action `findhomeissensorsearch` (open-astro/AlpacaBridge#2550 on stable/6.0, after the #2545 merge-down). The mount has the capability when `SupportedActions` lists that name (case-insensitive; AlpacaBridge lists it only while connected) and `Action("findhomeissensorsearch", "")` answers a JSON object whose `sensor_search` is the literal `true`. The reply's `method` and `model` are not read: nothing branches on them, nor on any brand, model or driver name (ADR 0003 rule 2). An action that is not listed, a failed `SupportedActions` read, a `NotConnected` or any other failed call, a reply that is not JSON, not an object, or has no boolean `sensor_search`: all mean false. The value is part of the session's capabilities, so a reconnect reads it again. On a mount with the capability, a Home that passes every guard of the entry above trusts the position for every reason, `at_home_on_connect`, `pose_jump_on_reconnect`, `at_home_without_command`, `pose_jump_in_session` and unknown ones included, with no `confirm-home`. The guards are unchanged: only a FindHome Ara sent in this session that returned without error is watched (a FindHome that throws is no Home, and the reason stays); it must be seen to run (AtHome false with a real Dec, and Slewing true or the Dec moving over 2°); it must end with two polls in a row at Home and not slewing; a poll that could not be read wipes what was seen; AtHome alone is never proof. The watch ends with no trust on any link-lifecycle change after the FindHome went out (the client is no longer the live one, or the session was reset by a reconnect, a trip or a disconnect), on a stop after the Home, or after 5 minutes. On a mount without the capability nothing changes. On a capable mount the refusal's `detail`, the confirm-home error and the Polar Align pre-flight `pose_verified` row's `detail` name Home as clearing the flag by itself, with no eye check. Every `mount-position-unverified` refusal carries `home_is_sensor_search` (true on a capable mount, false otherwise, the REST routes and the pre-flight alike); the client words its refusal text by it: true, with a reason other than `not_read_yet` or `stop_unconfirmed`, says Home clears the warning by itself.

**Reasoning:** Joey, 2026-11-22: "the mount knows where home is regardless of brand". The entry above kept the eye check for the model-suspect reasons because Ara could not tell a home-sensor search from a Home that drives by the mount's own model; the driver now says which it is. The iOptron HAE29C answers `sensor_search: true` (`method` `zero_sensor_search`); a mount whose Home is a stored-position GoTo answers false.

**Spec ref:** `Services/TelescopeService.PoseTrust.cs` (`HomeIsSensorSearchAction`, `ReadHomeIsSensorSearch`, `ParseHomeIsSensorSearchReply`, `TrustPoseAfterHomeSearchAsync`, `HomeWatchVoidedLocked`, `PositionUnverifiedDetail`), `Services/MountPoseTrust.cs` (`HomeSearchMayTrust`), `Services/TelescopeService.cs` (`ReadCapabilities`, `FindHomeAfterGuidingStoppedAsync`), `Services/IMountMotionControl.cs` (`HomeIsSensorSearch`), `Services/PolarAlignPreflightEvaluator.cs`, `Services/PolarAlignService.Preflight.cs`, `Contracts/EquipmentDtos.cs` (`TelescopeCapabilitiesDto`), `Contracts/Refusals/RefusalCatalog.cs` (`MountPositionUnverified`); client `lib/util/friendly_error.dart`, `lib/models/mount_status.dart` (`MountCapabilities.homeIsSensorSearch`), `lib/screens/settings/panels/equipment_mount_panel.dart`, `lib/screens/simple/simple_device_windows.dart`.

**Related:** #2173, open-astro/AlpacaBridge#2550 (after #2545), ADR 0024 rule 4, ADR 0003 rule 2; tests `MountPoseTrustTest`, `TelescopePositionUnverifiedTest`, `PolarAlignPreflightEvaluatorTest`, `PolarAlignServiceTest`, `RefusalHandlerTest`, `equipment_mount_panel_test.dart`, `simple_mount_window_test.dart`, `friendly_error_refusal_test.dart`.

## 2026-11-22 — Clear an unverified mount position with a plate solve: `GET`/`POST /equipment/telescope/verify-position-by-solve`, `POST …/verify-position-by-solve/sync`, three refusal causes (#2173)

**Endpoint(s) or area:** new `GET /api/v1/equipment/telescope/verify-position-by-solve` (`PoseSolveAvailabilityDto`), `POST /api/v1/equipment/telescope/verify-position-by-solve` and `POST /api/v1/equipment/telescope/verify-position-by-solve/sync` (body `PoseSolveSyncRequestDto`, both answer `PoseSolveCheckResultDto`); the `RefusalReason` schema gains `pose-check-not-needed`, `pose-sync-not-offered` and `mount-not-connected` (appended after `polar-align-move-not-confirmed`).

**Decision:** amends the 2026-11-22 #2173 Home entry: a plate solve is a third way out of an unverified position, beside Home and `confirm-home`. `GET` answers `available` (true only while the position is unverified, ASTAP and a star database are installed, and the camera is idle), `camera` (`main`, or `guide` only when no main camera is connected; null when none) and `unavailable_reason` (`not_needed`, `mount_not_connected`, `no_camera`, `camera_busy`, `solver_not_set`, `optics_not_set`, null when available). `POST` sends the mount no motion of any kind, so it runs while unverified: it reads the mount fresh (RA, Dec, Slewing, pier side), takes one 2 s exposure through the existing solve pipeline (the main camera through the §57.4 Verify Position capture, the guide camera through the guider under ADR 0016 custody, `CameraUse.PoseCheck`; blind if the near solve misses), and reads the mount again. A Dec past ±90° is folded first (Dec 180° − Dec, RA + 12 h), and the solve is put in the mount's own `EquatorialSystem` frame (J2000 or JNOW) before the angle between them is taken. The pier side is checked two ways: (a) the reported SideOfPier against the side the solved hour angle gives (`MeridianFlip.ExpectedPierSide`; no answer within 5° of a pole, with no site, or within the profile's past-meridian limit plus 1 h of the meridian or of hour angle 12 h, where the expected side changes), and (b) the solved position angle against the last trusted solve's for this mount, camera and rotator angle (kept in `{profileDir}/pose-solve-pa.json`): within 30° is the stored side, within 30° of 180° the other side, anything else a turned camera and no answer. With no stored angle, (a) decides alone; a German mount where neither check answers (near the meridian or the pole with no stored angle) ends as `pier_side_unknown`, not trusted. Either check disagreeing is `pier_side_disagrees`: no trust and no Sync offer. A German (or unknown-type) mount whose side no check could tell is `pier_side_unknown`, also no trust. Within max(0.5°, 2 × the solve's uncertainty, taken as 3 pixels of the frame's scale) with the pier side agreeing, the outcome is `trusted`: the flag clears for every reason (no eye check, no brand: ADR 0003), the change is logged and persisted in `mount-pose.json`, and the next runtime read says `position_unverified: false`; the trusted solve's position angle is stored only when the hour-angle check (a) answered, with the side (a) gave. The trust is refused (`mount_moved`) when the mount session changed or any Ara mount command or axis move came between the first read and the trust, when the mount slewed or the two reads differ by more than 0.1° plus the sky's sidereal drift, or when a read failed. Further off, the outcome is `mismatch` with the mount's and the sky's positions, `separation_degrees` and a `check_id`, which offers one Sync for 5 minutes in the same mount session. `POST …/sync` with that `check_id` (a missing one, a stale one, a used one or one from another session is `pose-sync-not-offered`; a wrong id uses up the offer) solves again, checks the pier side again, sends the existing mediator Sync (the motion owner, parked, mount clock, coordinate system and range guards apply; Polar Align's run refuses it with `polar-align-moving-mount`, #2123), re-reads the mount and takes a second solve: only a re-read and a second solve that both agree trust the position. A Sync that is refused is `sync_refused`; one the mount does not take, or a second solve that still disagrees, is `sync_not_taken`. A failed solve is `solve_failed`. Every outcome but `trusted` leaves the position unverified; Home and `confirm-home` stay the ways out. Refusals: `mount-not-connected`, `pose-check-not-needed` (trusted, or not read yet), `no-camera`, `camera-busy` (a busy main camera never falls back to the guide camera; a guide camera held by guiding, polar alignment, focusing or the live view is busy and is never taken from them), `solver-not-set`, `optics-not-set`, `gate-stuck`, `storage-unavailable`, `capture-settings-unsupported`. One check runs at a time; a second caller waits. `detail` is an English sentence for the log; the app words each outcome in its language.

**Reasoning:** #2173 (Joey's idea): after a power loss the mount's model may be wrong, and Home then needs an eye check; a plate solve sees where the scope really points without moving it. The pier-side checks stop a mount whose model is a flip off from being trusted because its RA and Dec happen to match. The Sync is one tap and never automatic, and it is verified by a second solve because an AlpacaBridge Sync offset can leave a model that reads right once. One service function (`PoseSolveCheckService.VerifyPoseBySolveAsync`) holds the logic, so a later change can run it on a reconnect.

**Spec ref:** `Services/PoseSolveCheckService.cs`, `Services/PoseSolveCamera.cs`, `Services/PoseSolvePaStore.cs`, `Services/TelescopeService.PoseSolve.cs`, `Services/MountPoseTrust.cs` (`TrustBySolve`, `Commands`), `Contracts/PoseSolveCheckDtos.cs`, `Endpoints/EquipmentEndpoints.cs`.

**Related:** #2173, #2070, #2128, #2123, ADR 0022, ADR 0024 rule 4, ADR 0007, ADR 0016; tests `PoseSolveCheckServiceTest`, `PoseSolveCameraTest`, `PoseSolveSyncEndpointTest`, `pose_solve_check_test.dart`.

---

## 2026-11-24 — Removed: Polar Align's Move to start position (`POST /polaralign/move-to-start`, `move_to_start`, `polar_align_dec_motor_direction`, four refusal causes)

**Endpoint(s) or area:** removed: `POST /api/v1/equipment/polaralign/move-to-start` with `PolarAlignMoveToStartRequestDto` and `PolarAlignMoveToStartResultDto`. From `GET /api/v1/equipment/polaralign/preflight` (`PolarAlignPreflightDto`): the `move_to_start` key (`PolarAlignMoveToStartOfferDto`). The profile section `polar_align_dec_motor_direction` (`PolarAlignDecMotorDirectionDto`). The Refusal causes `polar-align-run-active`, `polar-align-cannot-move-dec`, `polar-align-move-to-start-not-needed` and `polar-align-move-not-confirmed`. `IMountMotionControl.CanMoveSecondaryAxis`.

**Decision:** Polar Align no longer moves the Dec axis: the Dec move, its 0.3° probe, the leg that leaves the pole, the wait at the pole, the saved Dec motor direction and the `ra_moved` failure reason are gone, in the daemon and in the app. `POST /polaralign/motor-direction/retest` forgets the RA direction alone again. A start within 3° of the pole is still refused with `polar-align-on-axis`, with no offer beside it. A profile file that still holds `polar_align_dec_motor_direction` loads as before; the key is ignored and dropped on the next write. This supersedes the 2026-11-21 #2166 entry above and the Dec-move sentences of the #2067/#2081/#2083 turn-guard entry; the motor clock stop of that entry stays for the RA turn.

**Reasoning:** Polar Align is being redesigned to start from the mount's Home position (Joey, 2026-11-24), so nothing has to move the scope off the pole first, and code outside that flow is deleted rather than kept.

**Spec ref:** `Endpoints/EquipmentEndpoints.cs` (`MapPolarAlign`), `Contracts/EquipmentDtos.cs`, `Contracts/ProfileDtos.cs`, `Contracts/ProfileSnapshotDto.cs`, `Contracts/Refusals/RefusalCatalog.cs`, `Services/PolarAlignPreflightEvaluator.cs`, `Services/ProfileSections.cs`, `Services/IMountMotionControl.cs`, `openapi.yaml`; client `lib/models/polar_align.dart`, `lib/services/polar_align_api.dart`, `lib/services/refusal.dart`, `lib/widgets/imaging/polar_preflight_checklist.dart`.

**Related:** #2166, #2180, #2189, ADR 0022, ADR 0012; tests `RefusalHandlerTest`, `OpenApiContractSnapshotTest`, `ProfileSectionTableTest`.

---

## 2026-11-24 — Polar Align: timed RA turns judged by the plate solves; a start from Home, no checklist or confirmations (`polar-align-not-home`)


*(Superseded in part by the 2026-11-24 "Done chains" entry at the end of this log: the start body's `stage` is removed, and the fit's 5° limit on a solved turn is replaced by a ratio (0.3 to 3 times the told turn). The start from Home, `polar-align-not-home`, the timed turn and the removals stand.)*
**Endpoint(s) or area:** removed: `GET /api/v1/equipment/polaralign/start-plan` (`PolarAlignStartPlanDto`), `GET /api/v1/equipment/polaralign/preflight` (`PolarAlignPreflightDto`, `PolarAlignPreflightCheckDto`, `PolarAlignPreflightPlannedDto`), `POST /api/v1/equipment/polaralign/next`, `GET /api/v1/equipment/polaralign/motor-direction` and `POST /api/v1/equipment/polaralign/motor-direction/retest` (`PolarAlignMotorDirectionStateDto`); each now answers 404. `POST /api/v1/equipment/polaralign/start` (`PolarAlignStartRequestDto`) keeps only `stage` (`fine` | `check`, absent = `fine`); `confirmed`, `direction`, `new_origin` and `direction_test` are gone (an older app's body that still carries them is read without them), and the `coarse` stage is a 400. `GET /api/v1/equipment/polaralign/status` (`PolarAlignStateDto`) loses `waiting_for_home` and `dec_spread_arcsec`; its `check_result` and the `polar_align.checked` payload lose `dec_spread_arcsec`; the `polar_align.progress` payload loses `dec_spread_arcsec`. Profile: `polar_align.mount_clearance` (`PolarAlignMountClearanceDto`) and the section `polar_align_motor_direction` (`PolarAlignMotorDirectionDto`) are removed. Refusal causes removed: `polar-align-unconfirmed`, `polar-align-sweep-limit`, `polar-align-on-axis`, `polar-align-pointing-unknown`, `polar-align-pose-ambiguous`, `polar-align-clearance-not-confirmed`, `polar-align-already-running`, `polar-align-site-not-set`, `polar-align-alt-az-mount`, `polar-align-cannot-move-axis`. New Refusal cause (409, no parameters), after `polar-align-mount-parked` in the `RefusalReason` enum: `polar-align-not-home`. `polar_align.error` reasons removed: `slew_stalled`, `slew_timeout`, `dec_moved`, `pier_changed`, `pier_flip`, `turn_mismatch`, `turn_wrong_way`, `sweep_limit`, `pointing_unknown`, `pose_ambiguous`, `on_axis`, `mount_busy`. Server-internal: `IMountMotionControl` loses `ReadPositionNowAsync`, `ReadPoseNowAsync` and `CanMovePrimaryAxis`; `TelescopeService` no longer reads CanMoveAxis(Primary), DriverVersion or DriverInfo at connect.

**Decision:** every run starts from the mount's Home position (tube at the pole, counterweights down). A start is refused with `polar-align-not-home` when the mount reports CanFindHome and does not report AtHome (the daemon's cached mount state); a mount that cannot find Home is not asked. A start keeps these refusals and no others: the guider not connected, the guider guiding or calibrating or another motion owner (`polar-align-mount-busy`), the guide camera's custody, the mount not connected, the mount parked (`polar-align-mount-parked`), no site latitude, the mount clock gate (`mount-clock-not-verified`), an unverified mount position (`mount-position-unverified`, the mount layer's own refusal, which its motor command would meet anyway), and the main camera's solver not available when `polar_align.camera` is `main`. There is no pre-flight list, no start plan and no confirmation; a start at the pole is accepted. A turn is timed, not read: the RA motor runs at the fastest rate the mount offers at or below 3°/s (never above, one rate, no slow zone) for degrees / rate seconds on the daemon's monotonic clock (waits are whole milliseconds, rounded up), its lease (3 s) renewed every second, then MoveAxis 0, then a fixed 2.5 s settle. No mount reading is taken during or after a turn. A stop from outside (Stop Mount, Emergency Stop, a park, a Find Home, a pad stop) still ends the run and gets no renewal, a Stop or failure stops the motor on every exit, a refused motor command is `slew_failed` (the mount layer's own refusal keeps its sentence), and the run's exit (confirmed stop, fences, takeover, tracking) is unchanged. The turns go the way `polar_align.east_direction` says (a positive motor rate for east), the same way on every run. The first frame of a measurement is looked for at the celestial pole of the site's hemisphere, each later one at the solve before it. The three-point fit is cross-checked against the turns the motor was told: it fails as `axis_fit_failed` when two of the three solved points are closer than 20″ on the sky ("the three frames show the same field": the mount did not turn, or the camera looks straight down the RA axis; this replaces the 1° minimum cone), or when the size of a solved turn (the turn about the fitted axis, plus the Earth's turn tracking followed between the two points) differs from the size of the told turn by more than 5°. Only sizes are compared, so a driver whose positive rate turns RA the other way still fits. The stages are `fine` (the measurement and the live adjust loop) and `check`; both measure with `polar_align.camera`. A Check from the adjust loop makes the same start checks first, so on a mount that can find Home it is refused with `polar-align-not-home` while the loop runs on. A profile file that still holds `mount_clearance` or `polar_align_motor_direction` loads as before; the keys are ignored and dropped on the next write.

**Reasoning:** on a real rig (iOptron HAE29C over Wi-Fi, mount replies stalling 1–4 s) Polar Align failed 15 of 15 attempts, each killed by one of its own verifications of the mount's readings. The owner's decision (Joey, 2026-11-24): base it on NINA's three-point alignment, start from Home where two 10° RA turns are safe on any equatorial mount, let the plate solves be the truth about what the mount did, and delete the machinery that made a start from an arbitrary pose safe.

**Spec ref:** `Services/PolarAlignService.cs`, `Services/PolarAlignService.Turn.cs`, `Services/PolarAlignService.Stages.cs`, `Services/PolarAlignService.MotionOwner.cs`, `Services/PolarAlignService.MountStop.cs`, `Endpoints/EquipmentEndpoints.cs` (`MapPolarAlign`), `Contracts/EquipmentDtos.cs`, `Contracts/ProfileDtos.cs`, `Contracts/ProfileSnapshotDto.cs`, `Contracts/Refusals/RefusalCatalog.cs`, `Services/ProfileSections.cs`, `Services/IMountMotionControl.cs`, `Services/TelescopeService.FreshReads.cs`, `openapi.yaml`; client `lib/models/polar_align.dart`, `lib/services/polar_align_api.dart`, `lib/services/refusal.dart`, `lib/widgets/imaging/polar_align_panel.dart`, `lib/screens/simple/simple_polar_panel.dart`.

**Related:** #2048, #2066, #2067, #2068, #2081, #2082, #2083, #2089, #2165, #2167, ADR 0022, ADR 0024; tests `PolarAlignServiceTest` (Turn, Start), `PolarAlignGeometryTest`, `EquipmentEndpointsPolarAlignHttpTest`, `RefusalHandlerTest`, `OpenApiContractSnapshotTest`, `ProfileSectionTableTest`.

---

## 2026-11-24 — Polar Align: Done chains into Home, verify, Home (`homing`, `home_failed`); Start has no stage; `check_step_deg` and `stop_tracking_when_done` removed

**Endpoint(s) or area:** `POST /api/v1/equipment/polaralign/start` takes no body (`PolarAlignStartRequestDto` and its `stage` are removed; whatever body is sent is ignored). `POST /api/v1/equipment/polaralign/complete` answers 202 at once and no longer ends the run. `POST /api/v1/equipment/polaralign/stop` is unchanged and works at every moment of the run. `GET /api/v1/equipment/polaralign/status` (`PolarAlignStateDto`): `state` gains `homing` (`idle | seeding | adjusting | paused | homing | checking | checked | stopped | failed`); `stage` is `align` or `verify` (were `fine` and `check`), or null before any run. WS: `polar_align.stage` gains `check_result` (the keys of the status's `check_result`, present only once the verdict is known); `polar_align.error` gains the reason `home_failed`. `GET`/`PUT /api/v1/profile/polar-align` (`PolarAlignSettingsDto`) loses `check_step_deg` and `stop_tracking_when_done`.

**Decision:** one run is Home → Start → the three-point measurement → the live adjust loop → Done → Home → the verify measurement → Home → `checked`. Start is refused as before, `polar-align-not-home` included. Done is accepted while the run is `adjusting` or `paused`: the run task ends its loop, records the adjust readout as before (`last_result`, the session row with outcome `complete`), stops the mount and confirms it with the exit's own stop, ends the Polar Aligner's motors, and goes on by itself. It sends the mount Home with the mount's own Find Home through `ITelescopeMediator.FindHome` (state `homing`), makes the three-point measurement again with turns of `seed_rotation_deg` (state `checking`, `check_solves_done` 0 to 3), sends the mount Home again (`homing`), stops and confirms it, turns tracking off, and ends `checked`. `stage` is `align` through `seeding`, `adjusting` and `paused`, and `verify` from Done on. `polar_align.stage` announces each state of the chain and each counted solve. `check_result` is on the status, and on the `polar_align.stage` event of the last `homing`, as soon as the verify measurement has its verdict; `polar_align.checked`, payload unchanged, is published only once the mount is back Home and stopped. `check_result.fine_error_arcmin` and `fine_delta_arcmin` compare the verdict with the adjust readout at Done of the same run; nothing is kept across runs. Done at any other moment (no run, `seeding`, `homing`, `checking`, `checked`) is an accept that does nothing: it publishes no event and changes no state, so a Done on `checked` no longer turns the state to `stopped`. Stop during the chain cancels the run, sends AbortSlew (a Find Home in flight is aborted) and MoveAxis 0, confirms the stop and ends `stopped`, the mount where it is. A mount whose `CanFindHome` is false makes no Home trip: after Done the state goes straight to `checking`, the verify measurement turns the opposite way to the align measurement (which brings the tube back to where the run started), and the run ends `checked` there. A Find Home the mount refuses or does not finish ends the run `failed` with reason `home_failed`, the mount stopped. Polar Align holds the mount's motion owner for the whole run and lends it to its own Find Home (the telescope service refuses a mediator Find Home while a routine holds the mount); meanwhile `polar-align-moving-mount` still refuses a REST GoTo, sync, pad move, Park and Home. A stop the run did not raise (Stop Mount, Emergency Stop, a park or a Find Home from outside) ends the run during the chain as at any other time (`slew_aborted_externally`). Every end of a run turns tracking off; the one hand-back left is Guiding taking the camera from an open run. Three limits change with it. The three-point fit refuses a solved turn only when it is under 0.3 or over 3 times the told turn (was: more than 5° from it); `turn_mismatch_deg` keeps its meaning. The stop's confirmation counts a mount reading when the mount sampled it (`MountReading.ReadAtUtc`) after the last stop round went out, whatever its age on arrival (was: under 2 s old); the (0, 0) placeholder and a missing reading still never count. A timed turn sends no lease renewal once the lease already granted outlasts the turn's end by 0.5 s.

**Reasoning:** the owner's redesign (Joey, 2026-11-24) after 15 of 15 failed runs on a real rig: one button starts Polar Align and one button (Done) finishes it, the alignment is verified without the user asking, and the mount ends at Home ready to image. The three limits were tuned for a wired mount: over Wi-Fi a motor stop that stalls 1 to 4 s overruns a 10° turn by 2° to 8°, a reply that stalls is older than 2 s when it arrives, and a renewal that stalls near a turn's end holds the stop back.

**Spec ref:** `Services/PolarAlignService.Chain.cs`, `Services/PolarAlignService.cs`, `Services/PolarAlignService.Stages.cs`, `Services/PolarAlignService.Turn.cs`, `Services/PolarAlignService.MountStop.cs`, `Services/PolarAlignService.MotionOwner.cs`, `Services/IEquipmentServices.cs` (`IPolarAlignService`), `Endpoints/EquipmentEndpoints.cs` (`MapPolarAlign`), `Contracts/EquipmentDtos.cs`, `Contracts/ProfileDtos.cs`, `Services/PolarAlignSettingsClamp.cs`, `Services/ProfileSections.cs`, `openapi.yaml`.

**Related:** #2048, #2066, #2069, #2072, #2082, ADR 0024; tests `PolarAlignServiceTest` (Chain, Turn, StopContract), `EquipmentEndpointsPolarAlignHttpTest`, `ProfilePolarAlignEndpointTest`, `OpenApiContractSnapshotTest`.

## 2026-11-25 — #2140 position limits bind every asker; a person's move asks what holds the mount; `mount_parked`

**Endpoint(s) or area:** `POST /api/v1/equipment/telescope/slew`, `/park`, `/home` (409 `run_in_progress`, new 409 `mount_held`, new 409 `mount_parked` on `/home`); the sequencer's GoTo, Center and the meridian flip (no endpoint: the instruction fails, and a Warning notification in the Sequence category is posted).

**Decision:** the lowest altitude (`below-horizon-limit`), the clearance limit (`above-clearance-limit`, #1589, while it is on) and the counterweight (`counterweight-limit`) now refuse a Session's GoTo, a Center and a meridian flip too, not only a person's GoTo: the instruction fails carrying the Refusal, a notice says why ("GoTo refused — the target is below the horizon limit" / "— the target is above the clearance limit" / "— past the counterweight limit"), and the flip's flight check refuses with the Refusal's text and cause token. The safety and fault parks, the shutdown park and Emergency Stop are never refused by a position limit; no position limit binds a park or a home. A person's GoTo, park and home are refused while anything holds the mount in Rig Occupancy (a Session, a polar alignment, a Center or End Night; not Live View or the camera routines): a Session answers `run_in_progress`, and `force` skips it, only for a GoTo; any other holder answers `mount_held`, which `force` does not skip, so the client does not offer to force it. The text names the holder ("a sequence is running: …", "centering is running and holds the mount, so the GoTo was not sent. Stop it first."). A person's Find Home from a parked mount answers 409 `mount_parked`; a park on a parked mount is accepted. The client keys on the titles, not the texts.

**Reasoning:** #2140 (Diego, 2026-11-21): a limit the person set protects the rig only when every asker is bound by it. The open points were settled by the user on 2026-11-25 (the position check #2070 stays on park and home; "the mount is held" binds only a person; `force` skips only a sequence; a home from park is refused).

**Spec ref:** `Services/MoveAdmission.cs` (`RulesFor`, `LimitRefusal`, `MountHeldRefusal`), `Services/TelescopeService.cs` (`ThrowUnlessPersonAdmitted`, `FindHomeAsync`), `Services/TelescopeService.Mediator.cs` (`ThrowIfPastALimitAsync`, `RunMountCommandAsync`), `Services/MeridianFlipExecutor.cs` (`PreFlipFlightCheck`), `Endpoints/EquipmentEndpoints.cs`. Tests `MoveAdmissionTableTest`, `PositionLimitsTest`, `EquipmentEndpointsSlewTest`, `MeridianFlipExecutorTest`. `openapi.yaml` is unchanged: the 409s were already declared.

**Related:** #2140, #2139, #2141, #2070, #2073, #2044, #1589, ADR 0025, 0026

## 2026-12-01 — Use telescope side of pier: `meridian_use_side_of_pier` (#1589)

**Endpoint(s) or area:** `GET`/`PUT /api/v1/profile/safety` (`SafetyPoliciesDto` gains `meridian_use_side_of_pier`, boolean, default true, appended, not required). The notification a completed flip on an unconfirmed profile posts gains a third wording, and the pier-side failure and warning texts now name this switch instead of telling the user to turn flip safety off. No new route, refusal or event.

**Decision:** the field is NINA's "Use Telescope Side Of Pier" (`IMeridianFlipSettings.UseSideOfPier`), which Ara's flip trigger already carried but never set, so it was always on. `true` (the default; a stored profile, a PUT body or a share file without the key reads `true`, so an upgraded profile behaves as before): the flip-time rule and the trigger trust the pier side the mount reports (a flip the mount says is already done is deferred 12 h; a late flip is rescued for an hour), the flip slew writes the destination pier side first when the driver allows it, and the executor compares the pier side before and after the slew (§58.5). `false`: the reported pier side decides nothing. The flip is due by time alone (hour angle plus the flip window, with the trigger's own 11 h memory of its last flip at that position standing in for "already flipped"), the flip is a plain GoTo, and the executor does not compare the pier side after the slew: no failure for an unchanged pier side with `flip_safety_enabled` on, no "may not have flipped" warning with it off, `first_flip_pier_side_changed` records false and the confirm notification says "Use telescope side of pier" is off for this profile, so check by eye. The flight check, the watchdog, the re-center gate and the safe rest are unchanged. The flip memory is NINA's rule and NINA's code, unchanged: each trigger remembers its own last flip (less than 11 h ago, within 20 arcminutes of the mount's position). The daemon keeps no flip memory of its own. A plan the client builds has one trigger per target (next entry), so that memory covers every filter of the target, a pause and resume, and a flip whose guiding did not come back. It does not cover a trigger that never made the flip. With the switch off, and only while the target is less than 10 minutes past the meridian, the flip routine runs once more when: the same target is queued as two blocks; a run is stopped and started again (the daemon builds new triggers at each start, NINA keeps them); a stored run with one trigger per filter loop, or one built by a client that predates the next entry, changes filter; or the next panel of a mosaic, a block and a trigger of its own, starts while it is itself inside those minutes (close panels cross the meridian minutes apart; the same in NINA with a trigger per target). In the first two the new block's go-to, guiding start and autofocus usually outlast those minutes. The repeat is a full flip routine: a plain GoTo to where the mount already is (no pier-side write), settle, re-center, guiding restart or recalibration, and the 60 s alert on an unconfirmed profile. The mount stays on its side; if the re-center fails the run pauses and the mount goes to safe rest, like any failed flip. Left as NINA has it too: a run that starts with no flip on record on a target between "Stop before meridian" and 10 minutes past the meridian runs the flip routine once, and with the switch on a mount that reports no pier side repeats the flip inside the window (turn the switch off for such a mount; replaced by the 2026-12-02 entry "A mount that reports no pier side is flipped once per target", so such a mount needs no change). The field is client-owned (a PUT writes it), kept in a share like `flip_safety_enabled`, and a saved change reaches the running daemon at once (the next item boundary reads it). Not changed: the dome follower and the mount position Check still read the reported pier side, the guider reads the pier side from the mount itself, and frame headers record the reported side.

**Reasoning:** the owner's decision (2026-12-01): expose it like NINA. A driver that takes the pier side from the sign of the hour angle (AlpacaBridge's iOptron and ZWO drivers) reports the after-flip side the moment the target crosses the meridian, so with the setting on Ara reads "already flipped" and defers the flip 12 h. NINA gives the user this switch for such mounts; Ara had the logic and no way to reach it. NINA has no after-flip pier-side check, and leaving Ara's in place with the switch off would fire the flip and then fail it on the same untrustworthy reading.

**Spec ref:** `Contracts/ProfileDtos.cs` (`SafetyPoliciesDto`), `Services/ProfileSections.cs`, `Services/StoreBackedProfileService.cs` (`ProfileStoreMapper.ApplyMeridian`), `Services/MeridianFlipExecutor.cs` (`VerifySideOfPier`, `RecordCompletedFlip`), `openapi.yaml`; readers `OpenAstroAra.Astrometry/MeridianFlip.cs`, `OpenAstroAra.Sequencer/Trigger/MeridianFlip/MeridianFlipTrigger.cs`, `Services/TelescopeService.Mediator.cs`.

**Related:** #1589; tests `StoreBackedProfileServiceMeridianTest`, `MeridianFlipTriggerTest`, `MeridianFlipExecutorTest`, `DaemonProfileWriteEventTest`, `ProfileSectionTableTest`, `OpenApiContractSnapshotTest`.

## 2026-12-02 — One meridian flip trigger per target: the Imaging group in a built run (#1589)

**Endpoint(s) or area:** the sequence body the client builds for a target (`buildTargetBlock`: the planner, mosaics, Add to Sequence, the Simple Mode queue), and its reader `GET /api/v1/sequences/{id}/plan` with `plan_frames_done`. No new field, type, route or schema version (ADR 0018: the body is NINA's format).

**Decision:** a built target block carries exactly one `MeridianFlipTrigger`, on the one container that holds all of the target's light frames. One filter (no plan, or a plan of one step): unchanged, the single imaging loop carries Loop x N, the dawn stop and the trigger, last. Two or more filters: the block holds, after the go-to, the first Switch Filter, the cool, guiding start, autofocus and probe, one plain `SequentialContainer` named `Imaging` (the group), then the after-target flats. The group's conditions are Loop x 1 and the dawn stop when set; its one trigger is the flip trigger (`RecalibrateGuider` as before). Inside it: `<F1> Imaging`, Switch Filter F2 (or Wait for User on a hand-swap rig), `<F2> Imaging`, and so on. A filter loop inside the group keeps Loop x N and its autofocus, dither, guard and re-centre triggers, and has no flip trigger and no dawn stop of its own. The dawn stop therefore sits on the block and on the group (or the single loop); the engine asks a parent's conditions before every nested frame with that frame as the next item, so no frame starts that would end after dawn. The client's dawn helpers set, switch and clear the dawn on the block and on its direct child containers that have a Loop condition, which covers both shapes; deeper down (a filter loop inside the group) they add none, switch one the user added, and clear it with the rest or when its container has no Loop condition. The trigger is never on the block: the engine asks a container's triggers before each of its direct children and never from outside it, so on the block it would be asked before the first go-to (from wherever the mount was left), before the guiding start and autofocus, and during the flats. On the group it is asked before each filter loop, before each filter change and before every frame. A flip that falls at a filter change runs with the outgoing filter still in place (its re-center solve and any after-flip refocus), as in NINA. The plan route reads both shapes: a block's child container that has no Take Exposure of its own, holds containers and runs once (no Loop condition, or Loop x 1) is walked in place (it is not a row and adds nothing to `plan_frames_done`; a container that repeats its loops, Loop x N, stays one row that counts its passes), the filter name carries in from the block's Switch Filter, and the gain is read through it. Stored runs with one trigger per filter loop are legal NINA and are left as they are: not rewritten on load, not changed by the daemon. Create the run again to get the single trigger; a Simple Mode queue is rebuilt each night. A daemon older than this entry serves such a target's plan as one row for the whole target (the first filter's name, no exposure, 0 of 1) in place of its filter rows, counts 1 frame for it in `plan_frames_done` in place of the target's frames (0 until the target is done, then 1), and reports no gain; no client reads any of the three today.

**Reasoning:** the owner's decision (2026-12-02): one flip trigger on the target, like NINA. One trigger per filter loop (#1746) made each loop's trigger blind to the flip the loop before it made, which with `meridian_use_side_of_pier` off needed a daemon-wide flip memory and a guard NINA does not have. One trigger per target lets NINA's own per-trigger memory do the work, with no rule added to the trigger. The group, rather than the block, keeps what #1746 found on the simulator from coming back (a trigger on the block fired before the first slew) without a non-NINA "only before a light frame" rule in the trigger.

**Spec ref:** `client/openastroara_client/lib/models/sequence/imaging_run_body.dart` (`buildTargetBlock`, `kImagingGroupName`, `withDawnStop`, `inheritDawnStop`), `client/openastroara_client/lib/models/sequence/loop_summary.dart` (`exposureRepeatLine`), `Services/SequencePlanBuilder.cs`; unchanged readers `Services/SequencerService.cs` (`FindFlipTrigger`, `FindActiveTarget`), `OpenAstroAra.Sequencer/Utility/UnguidedExposureWriter.cs`, `OpenAstroAra.Sequencer/Utility/ItemUtility.cs` (`GetMeridianFlipTime`, `ResolveTargetName`), `OpenAstroAra.Sequencer/Container/ExecutionStrategy/SequentialStrategy.cs`.

**Related:** #1589, #1746, #1560, #1875, ADR 0004, ADR 0010, ADR 0018; tests `imaging_run_body_test.dart`, `loop_summary_test.dart`, `SequencePlanTest`, `UnguidedExposureCeilingTest`, `SequentialStrategyConditionSemanticsTest`, `MeridianFlipTriggerPlacementTest`.

## 2026-12-02 — A mount that reports no pier side is flipped once per target with `meridian_use_side_of_pier` on (#1589)

**Endpoint(s) or area:** the meridian flip trigger's answer at an item boundary, and through it `meridian_flip.state` of the run state (`none_tonight` after the flip). No new field, route, refusal, event or wording.

**Decision:** this replaces one sentence of the 2026-12-01 entry ("with the switch on a mount that reports no pier side repeats the flip inside the window (turn the switch off for such a mount)"). With `meridian_use_side_of_pier` true, a boundary at which the mount's pier side reads `pierUnknown` (a driver with no SideOfPier, or a read that failed, which the telescope service serves as unknown) reads the trigger's own flip memory exactly as with the switch false: less than 11 h since this trigger's last flip and within 20 arcminutes of where it flipped means no flip is due, and the forecast is `none_tonight`. A boundary at which the side is known never reads the memory: a mount that says it is still on the old side inside the window is flipped again, as before. So on a mount whose side read fails on and off, that repeat waits for the next boundary that reads a known side. The memory is written as before, after a flip that worked and after one whose guiding did not come back; a failed flip writes nothing and is tried again after Resume. Nothing else moves: the flip time for an unknown side was already worked out by time alone (NINA's rule), the executor still only logs that it cannot verify an unknown side, and the first-flip notification still says the mount did not report its pier side, so check by eye. The repeat cases the 2026-12-01 entry lists for the switch off (the same target queued as two blocks, a run stopped and started again, a stored run with one trigger per filter loop, close mosaic panels, a run that starts just after the meridian) hold for a mount with no pier side too, since each is a trigger that never made the flip. The cost, the same as with the switch false: a flip go-to that leaves a mount with no pier side on its old side (the mount's own flip point is later than the go-to, which goes out 5 minutes past the meridian) is written to the memory as a flip, is not tried again, and the run ends `completed`; before, a repeat inside the window could flip such a mount by chance. Not changed: with the switch on and `flip_safety_enabled` off, a mount that reports the same known side after the flip is still flipped again at each boundary, inside the window and for about an hour after the meridian by the trigger's late-flip rule (turn the switch off for that mount).

**Reasoning:** NINA has the same hole, and Ara goes one clause past NINA's source here. NINA goes by time alone for an unknown side (its flip-time rule and its trigger both log that they ignore the side) but reads its flip memory only with the switch off, so on such a mount it runs the flip again at every boundary while the window is open. The window is 5 to 10 minutes on every profile, so this was reached on default settings: the simulated night with one-minute frames ran the flip routine five times where one was due. The fix finishes NINA's own fallback instead of telling the user to turn the switch off. It keys on the side read at that boundary, not on the side at flip time, so it also covers one failed read on a mount that reports its side. Reading the memory whatever the side says was rejected: a trusted side that says the mount did not flip must win.

**Spec ref:** `OpenAstroAra.Sequencer/Trigger/MeridianFlip/MeridianFlipTrigger.cs` (`AlreadyFlippedHere`, read by `ShouldTrigger` and `Forecast`); unchanged readers `OpenAstroAra.Astrometry/MeridianFlip.cs`, `Services/TelescopeService.Mediator.cs`, `Services/MeridianFlipExecutor.cs` (`VerifySideOfPier`).

**Related:** #1589; tests `MeridianFlipTriggerTest`, `MeridianFlipNightWalkTest`, `MeridianFlipEndToEndTest`, `MeridianFlipTargetTriggerEndToEndTest`.

## 2026-12-02 — Resume after a failed meridian flip: no frame on a mount at rest (#1589)

**Endpoint(s) or area:** `POST /api/v1/sequences/{id}/resume` and `POST /api/v1/sequences/{id}/pause` (bodies and 202 unchanged), the `sequence.paused` and `sequence.resumed` events, `current_instruction_description` on the run state, two notifications. No new field, type, route or refusal.

**Decision:** amends the 2026-07-27 §38.10 entry for one case: the run is `paused_awaiting_user` after a meridian flip that failed without turning the mount (a flip whose only failure was guiding is not this case). The flip trigger remembers the failure ("flip owed") until it finds the mount connected, unparked and tracking, or until a flip works. While it is owed, Resume answers 202 and does one of four things.

**Hold:** the run stays `paused_awaiting_user`; no `sequence.resumed`; `sequence.paused` is published again with the reason in `current_instruction_description`; a Warning notification `Sequence still paused` carries the same sentence; the unattended-shutdown clock starts again; the mount is sent nothing. This is the answer when the mount is not connected or not tracking; when it is parked and the park was not the failed flip's own (the mount was already parked when the flip started, the flip left it tracking and something else parked it later, or the mount service counted a park, a Find Home, an Emergency Stop, a safety or fault reaction's park or stop, or the flip watchdog's abort since the run paused (a park from the app, the safety reaction or the unattended shutdown is counted; the reasons are an allow-list, and stops the service no longer keeps count as a park); a Stop Mount, Polar Align's own stop or a direction-pad stop alone is not a park, and a park made with the hand controller is not seen); when it is parked and the plan has no target, the run is no longer on the target it paused on, that target is not running, or the failed flip's trigger is not on that target's part of the plan (the trigger sits in the target, or the target sits under the trigger's container); when it is parked and the target is below the profile's horizon limit; and, with a target, parked or not, when Ara's unsafe verdict stands (a connected safety monitor reads unsafe, or the safety reaction holds the rig, which includes the weather limits; not when the profile's `on_unsafe` is `ignore`) or the target is inside the profile's pause around the meridian or would reach it while Ara brings the mount back (from `meridian_pause_min` minutes before the meridian, always 5 or more since 2026-12-04, plus the 5-minute bound of the §38.10 re-center, to the flip settings' minutes after it; the hour angle is taken from the target's coordinates of date, as the mount service's go-to does; the sentence gives the minutes left).

**Recover:** otherwise, with the mount parked by the failed flip or in use (the user unparked it, or the flip left it tracking), and the run still on the target it paused on: `sequence.resumed` is published, the state is `running` with the description `Resumed — unparking the mount and going back to the target` (or `Resumed — going back to the target` when no unpark is needed), and the daemon unparks the mount if it is parked, slews to the target through the mount service's ordinary slew (which turns tracking on and applies the clearance, clock and motion-owner refusals; it has no horizon check, so the recovery checks the horizon limit itself before an unpark) and then asks the flip trigger. When the flip is due (the mount is still on the side the flip must leave), the gate opens at once and the flip runs before any frame, with no re-center or refocus first (NINA asks its trigger before a Center step). Otherwise it runs the §38.10 re-center, with `recenter` taken as true whatever the body says; `refocus` is honoured as before. A Warning notification `Mount brought back after the failed flip` says the guider is still stopped. Only then does the pause gate open.

**Recovery failed** (the unpark or slew answered false or threw, the mount is not tracking afterwards, or the unsafe verdict came up on the way): the state goes back to `paused_awaiting_user`, `sequence.paused` is published with `Resume could not bring the mount back to the target: <reason>. <what the mount was left as>. Check the mount, then press Resume`, and a Critical notification `Sequence still paused` carries it. The reason is a plain sentence: a refusal keeps its own words, a move that did not end in time reads `the mount did not finish the move in time`, a driver error `the mount reported an error` (the log keeps the full text). **Mount stopped:** a Stop Mount, an Emergency Stop or a park counted by the mount service while the recovery unparks or slews ends the move at once (the recovery reads the mount's stop count); the reason is `the mount was stopped`, nothing more is sent to the mount (`Ara left it where it is`), and the run waits as above. A mount that the failed flip had parked is read: if it is no longer parked it is parked again (tracking stopped when the park fails). A mount the flip had not parked is left where it is. One try per Resume; the daemon never retries by itself. A second Resume while a recovery runs answers 202 and does nothing; Stop and Abort cancel a recovery and send the mount nothing more.

**Usual Resume:** the mount is in use and the plan has no target (or the run left it), or the mount is in use and the target is below the horizon limit: the §38.10 Resume goes on unchanged, and the trigger is asked again before the first frame.

**Pause during a resume refinement** (this recovery, and the §38.10 re-center and refocus in general): the run is `running` with its gate shut, so the Pause used to be dropped when the refinement opened the gate. Now it is kept, a user's Pause and a daemon pause (a safety reaction, Stop Mount) alike: the refinement finishes (the mount completes its slew and plate solve), then the state is `paused` with `sequence.paused` and the description `Paused`, the gate stays shut, and the paused target is kept for the next Resume. A Resume that arrives after that Pause and before the refinement ends cancels the Pause. *(A Stop Mount no longer lets the refinement finish: see the 2026-12-27 entry on Stop Mount, #2067.)*

Server-internal: after a pause that a trigger armed without waiting inside itself (only the flip trigger does), the sequential strategy asks the container's triggers again before the item, so after Resume the owed flip runs, or holds the run again, before any frame; `IMeridianFlipTrigger` gains `FlipOwed`, `ParkedByFailedFlip` and `MeridianPause`.

**Reasoning:** the failed flip's safe rest parks the mount, and NINA's trigger skips a parked mount, so a Resume with the mount still parked exposed the rest of the plan at the park position and ended `completed` (#1589). After a hand unpark the mount tracks at its park position, and Simple Mode's Resume always sends `recenter: false`, so the same frames were lost one step later. The owner's rules: Ara recovers by itself where that is safe, never hides a failure, and moves the mount only when asked; a tap on Resume is a request to carry on this run. Ara unparks only the flip's own park. It cannot see a park made with the hand controller after a hand unpark, so it takes that park for the flip's own; a Resume then unparks it. The plate solve is not optional after a recovery because the mount came from somewhere else.

**Spec ref:** `OpenAstroAra.Server/Services/SequencerService.FlipResume.cs`, `Services/SequencerService.cs` (`ResumeAsync`, `PauseAsync`, `RunState.EndResumeRefinement`), `Services/SequencerService.ResumeRefinement.cs`, `Program.cs` (the three resolvers), `OpenAstroAra.Sequencer/Trigger/MeridianFlip/MeridianFlipTrigger.cs` (`FlipOwed`, `ParkedByFailedFlip`, `FailedFlipRestLine`, `MeridianPause`), `OpenAstroAra.Sequencer/Container/ExecutionStrategy/SequentialStrategy.cs`.

**Related:** #1589; the 2026-07-27 §38.10 entry; tests `MeridianFlipEndToEndResumeParkedTest`, `SequencerFlipResumeTest`, `MeridianFlipTriggerOwedFlipTest`, `SequentialStrategyTriggerPauseTest`, `SequencerResumeRefinementTest` (`A_Pause_tapped_while_Resume_re_centres_keeps_the_run_paused_when_the_re_centre_ends`), `CompositionRootSmokeTest` (`Resume_after_a_failed_flip_reaches_the_live_mount_and_safety_monitor`, `Resume_after_a_failed_flip_reaches_the_live_safety_reaction`).

## 2026-12-02 — A guiding start that fails after a good meridian flip pauses the run on every plan (#1589)

**Endpoint(s) or area:** the run state and the notification after a meridian flip (`sequence.paused`, `GET /api/v1/sequences/{id}/state`, the notification inbox). No new field, type, route or setting.

**Decision:** after a flip whose slew, pier-side check and re-center passed, with `meridian_guider_recal` not `skip` and a guider that was guiding, the daemon starts guiding again and reads the answer on every plan. The guider is asked two times: a start that is refused, or that throws, is tried once more. A trigger with `RecalibrateGuider` (a Simple Mode plan, 2026-11-10 entry) makes its two asks inside one call (a new calibration, then the earlier one): after a refusal it is asked again only when the guider link dropped under it, and a call that throws is tried once more as on any plan. When the guider is not connected at that step, the daemon first waits for the link, one time, through the sequencer's guider connect (`IGuiderPort.ConnectAsync`, as Connect Equipment does): it waits on the guider service's own recovery inside `guider_retry_timeout_sec` (default 60) and never supersedes it. The reconnect the flight check uses is not used here: it is the user's connect, which cancels that recovery and dials once. When guiding still does not start: no safe rest (the mount keeps tracking on the new side, not parked), the critical notification "Guiding did not come back after the flip" (category safety, related entity `meridian_flip`) carries the guider's reason in plain words (`StartGuiding.PlainReason`: the guider's "all equipment must be connected first" reads "the guider's camera or mount is not connected", and the guider client's "Unable to get response from phd2" reads "the guider did not answer", for the Start Guiding step's pause too) and what to do, the run status reads "Guiding did not come back after the flip — check the guider, then press Resume", and the run goes to `pausedawaitinguser`, which starts the unattended-shutdown clock like any such pause (with `unattended_shutdown_enabled` off nothing parks the mount: it keeps tracking and the plan's end steps wait for Resume or Stop). The trigger records the flip, so Resume does not flip again. The completed flip is not recorded for the first-flip confirmation. **A park while the run waits** (the unattended shutdown's park after its clock runs out, the user's, the weather reaction's): the trigger remembers that guiding did not come back (`IMeridianFlipTrigger.GuidingLostAfterFlip`, cleared when it finds the mount connected, unparked and tracking, after a flip that worked, and by a failed flip, which owes a flip instead) and holds the run as the 2026-12-02 failed-flip Resume entry does, with its own sentences and no flip owed. Resume with the mount not connected, parked or not tracking answers 202 and holds: the run stays `paused_awaiting_user`, `sequence.paused` is published again with `The mount was parked while the run waited. Unpark it and point it at your target, then press Resume` (or `The mount is not connected. Connect it and point it at your target, then press Resume`, or `The mount is not tracking. Check it and point it at your target, then press Resume`) in `current_instruction_description`, the Warning `Sequence still paused` carries it, and the mount is sent nothing: no park is Ara's own here, since the flip worked. Resume with the mount in use on a plan with a target, while the run is still on the target it paused on: when the mount points more than 1° from that target (an unparked mount points at its park position; the pointing is read because a park made at the mount itself, by its hand controller or driver, is not counted by the mount service), the daemon goes back to the target as the failed-flip Resume does for a mount in use (`Resumed — going back to the target`, the same holds for unsafe conditions and the pause around the meridian, the same slew, the plate solve with `recenter` taken as true, the same failure path, which leaves the mount where it is), and the Warning notification is `Mount brought back to the target` (`Ara went back to the target after the mount was parked.`); guiding then comes back before the next frame (the next entry). Within 1°, or with no target, the usual §38.10 Resume goes on unchanged. The trigger holds the same line by itself before the next frame when the daemon has no mount to read. Before, the trigger skipped a parked mount (NINA's rule) and the rest of the plan was exposed on it, ending `completed`. Before, only a trigger with `RecalibrateGuider` did this, with a fixed text for a reason; any other plan ignored the answer, completed the flip and went on unguided. A guider error at this step (the star pick or the start throws, or is cancelled by anything but a Stop) is guiding that did not come back, on every plan; before, with `flip_safety_enabled` on, it was a failed flip and the mount was parked. A failed star pick alone does not stop the start (the guider's `guide` picks a star itself). A Stop during the guiding start or the wait for the link is a cancel, not this alert. The failed-flip path with `flip_safety_enabled` off still asks the guider once, and its "Meridian flip failed" notification now says the mount is unguided when the guider answered no, not only when it threw.

**Reasoning:** NINA drops the answer too (`MeridianFlipVM`: the result of its ResumeAutoguider step is not read), so NINA has no behaviour to copy that would not hide the failure. The rule is Ara's own from the Start Guiding step (#1875: one quiet retry, then pause awaiting the user) and the Simple Mode flip (#1716). The wait for a dropped link follows the rule for run code in `GuiderService.Sequencer.cs` ("never supersede a recovery pass: the sequencer isn't the user"). `on_guider_lost` is not read here, as it is not read by the Start Guiding step, Dither or the Simple Mode flip: it stays the policy for a lost guider link or a lost star. Resume starts guiding again before the next frame (the next entry), so the notification says to check the guider, then press Resume.

**Spec ref:** `Services/MeridianFlipExecutor.cs` (`GuidingRefusedAfterFlip`, `WaitForTheGuiderLink`, `GuidingDidNotComeBack`), `OpenAstroAra.Sequencer/Trigger/MeridianFlip/MeridianFlipTrigger.cs` (the `GuidingNotRestoredException` catch, `GuidingLostAfterFlip`, `GuidingLostRestLine`), `Services/SequencerService.FlipResume.cs` (`TryResumeAfterGuidingLoss`, `PointsAway`), `OpenAstroAra.Sequencer/SequenceItem/Guider/StartGuiding.cs` (`PlainReason`, now public), `Services/GuiderService.Sequencer.cs` (`ConnectAsync`).

**Related:** #1589, #1716, #1875; the 2026-12-02 failed-flip Resume entry; tests `MeridianFlipGuiderEndToEndTest`, `MeridianFlipExecutorTest`, `MeridianFlipTriggerTest`, `MeridianFlipTriggerOwedFlipTest`.

## 2026-12-02 — Resume after a meridian flip that left guiding down: guiding comes back before the next frame (#1589)

**Endpoint(s) or area:** `POST /api/v1/sequences/{id}/resume` (body and 202 unchanged), `current_instruction_description` on the run state, the `sequence.paused` event, two notifications. No new field, type, route or refusal.

**Decision:** amends the 2026-12-02 failed-flip Resume entry and the guiding-start entry above. A run is `paused_awaiting_user` after a meridian flip that stopped the guider of a guided run and did not bring guiding back: a flip that failed (its safe rest keeps the guider stopped), or a flip that worked but whose guiding did not come back (`Guiding did not come back after the flip`). The flip trigger of that target remembers that guiding is owed. After Resume, once the pause gate is open and before the next instruction, the trigger pays it: first the flip when one is still due, then the flip's own guider step of the entry above (one wait for a guider link that dropped, a star pick, then a start in the profile's `meridian_guider_recal` mode, asked two times; a plan with `RecalibrateGuider` asks for a new calibration with the earlier one as fallback), followed by the flip's settle. `current_instruction_description` reads `Resuming guiding` or `Recalibrating the guider` meanwhile. A guider that already reads as guiding (the user started it; it may still be calibrating or looking for a lost star) gets no star pick and no forced calibration, only a start without calibration, which the guider answers at once when it is guiding. That holds only while Ara does not move the mount: when Resume itself takes the mount back to the target (the failed-flip Resume entry, and after a flip whose guiding did not come back once the user unparked the mount), a guider that reads as guiding is stopped first, as before every go-to (best effort: a guider that cannot be read or will not stop does not block the move), and guiding is then owed whatever the run was at the flip, so it comes back after the move and the plate solve by the full step above. `meridian_guider_recal: skip` is read at each Resume and means nothing is started and nothing is owed. With `skip`, a guider that Resume's go-to stopped is not started again either, and the Warning notification after the move (`Mount brought back after the failed flip` or `Mount brought back to the target`) adds `Ara stopped guiding to move the mount. "Guiding after flip" is set to "Do not resume guiding", so Ara does not start it again: the frames left are unguided until you start guiding yourself.` An unguided run (the guider was idle when the flip started) owes nothing.

**Guiding did not start:** the state goes back to `paused_awaiting_user` with `sequence.paused`, no instruction runs, `current_instruction_description` is `Guiding did not start (<reason>) — check the guider, then press Resume to try again` (the Start Guiding step's sentence), and a Critical notification `Guiding did not start again` (category safety) carries the reason and the ways out: stop the run, or, when the guider is the reason, `skip` (with the note that the setting stays set and is to be set back). The reason is the guider's own (`LastStartError`, or the error it threw), `the guider is not connected`, or, with `check the mount` in place of `check the guider`, `the mount is not connected`, `the mount is parked`, `the mount is not tracking` or `the mount is still moving`: the guider is not asked on such a mount. One round of that step per Resume; the daemon never retries by itself, and its own resume (weather cleared, guider link back) does not release this pause. This pause sets `IMeridianFlipTrigger.GuidingLostAfterFlip` again (no flip is owed at that point), so a mount parked, stopped or disconnected while it waits holds the next Resume as the guiding-start entry above says, also after the user set `skip` as the notification offers; before, that Resume found nothing held and, with `skip`, the rest of the plan was exposed on the parked mount and the run ended `completed`. Stop and Abort cancel the start and post no notification.

**Changed from the entries above:** the Warning notifications `Mount brought back after the failed flip` and `Mount brought back to the target` now only say what was done to the mount; they no longer say that Ara has not started guiding. The critical notification `Guiding did not come back after the flip` and its run status say to check the guider, then press Resume (before: to start guiding first, since Resume did not). A run whose only failure was guiding, with the mount parked or stopped since, is held by Resume itself as the guiding-start entry above says; the guider is not asked until the mount is connected, unparked and tracking.

**Triggers asked again:** after a pause that a trigger armed without waiting inside itself (the failed-flip Resume entry), the triggers are asked again with no finished item (`previousItem` null). Each had its turn for the item that finished before the pause; a trigger that counts finished frames (`DitherAfterExposures`, `AutofocusAfterExposures`) counted that frame a second time, and a Dither that fired on the recount found the guider stopped and started it itself (no star pick, no new calibration, and on a plan with no target before the retried flip). The flip trigger reads only the next item.

Server-internal: `IMeridianFlipExecutor` gains `GuidingLeftStopped`, `RestoreGuiding` and `StopGuidingBeforeMountMove` (all with defaults); `IMeridianFlipTrigger` gains `StopGuidingBeforeMountMove` (true when it stopped a guider that was guiding) and `FlipDueNow` (the trigger's answer less guiding owed, which Resume's go-to reads to put a flip that is still due before its plate solve); `MeridianFlipTrigger.ShouldTrigger` also answers true while guiding is owed.

**Reasoning:** Resume only opened the pause gate, the retried flip found the guider stopped and took the run for an unguided one, and nothing else asked about guiding, so the rest of the plan was exposed unguided and the run ended `completed` with no word (#1589). NINA has no Resume; its flip brings guiding back whenever a guider is connected. The owner's rules: Ara recovers by itself and never hides a failure. The memory is per trigger, so per target: a flip can fail for each target of a night. Whether guiding is owed is not read back from the guider when the flip fails (its state arrives late, and "guiding" also covers calibrating and a lost star); asking a guider that is guiding to start costs nothing.

**Spec ref:** `OpenAstroAra.Sequencer/Trigger/MeridianFlip/MeridianFlipTrigger.cs` (`BringGuidingBack`, `ShouldTrigger`, `StopGuidingBeforeMountMove`), `OpenAstroAra.Sequencer/Trigger/MeridianFlip/IMeridianFlipExecutor.cs`, `OpenAstroAra.Sequencer/Interfaces/IMeridianFlipTrigger.cs`, `OpenAstroAra.Server/Services/MeridianFlipExecutor.cs` (`RestoreGuiding`, `GuidingRefusedAfterFlip`, `GuidingLeftStopped`, `StopGuidingBeforeMountMove`), `Services/SequencerService.FlipResume.cs`, `OpenAstroAra.Sequencer/Container/ExecutionStrategy/SequentialStrategy.cs`.

**Related:** #1589; the two entries above; tests `MeridianFlipTriggerOwedGuidingTest`, `MeridianFlipExecutorTest` (`Restoring_guiding_*`, `Before_resumes_go_to_*`), `MeridianFlipGuiderEndToEndTest`, `MeridianFlipEndToEndResumeParkedTest`, `SequencerFlipResumeTest`, `SequentialStrategyTriggerPauseTest`.

---

## 2026-12-16 — The first meridian flip learns `cal_flip_requires_dec_flip` (#1589)

**Endpoint(s) or area:** `cal_flip_requires_dec_flip` in `GET/PUT /api/v1/profile/guider-advanced` (no new key; the daemon can now write it), and what `meridian_guider_recal` `auto_restore` does after a flip. No new routes, keys or events; `openapi.yaml` does not change.

**Decision:** while `cal_flip_requires_dec_flip` is null, a flip of a guided run makes a full guider calibration after the re-center, as `full` does, also with `auto_restore` (and unset). `skip` still does not guide. The same holds when Resume brings guiding back after a failed flip. When the mount's pier side changed and guiding is back, the daemon compares the calibration from before the flip with the new one. The RA angle must have turned by 180° (within 30°). Then a Dec angle that turned by 180° (within 30°) gives `true` and one that stayed (within 30°) gives `false`. Anything else learns nothing. The answer goes to the guider (`set_mount_options`) and then into the profile; when the guider does not take it, the profile keeps null and the next flip calibrates again. A value that is already set is never changed. A mount swap (§42 gear change) sets it back to null.

**Reasoning:** on the rig (2026-12-15) an iOptron HAE29C flipped well, but the guider kept the Dec direction (its own default is off) and the mount needed it reversed: Dec ran from 0.5 to 16 px in a minute after the next dither. The guider cannot know the answer, and a wrong guess ruins the rest of the night, so Ara measures it once. On the second flip that night the fix learned `true` (RA -83.9° to 96.1°, Dec 9.5° to -172.4°) and Dec held through the dithers that followed.

**Compatibility:** an older client shows the learned value as if the user had set it. The first guided flip on a profile with no value takes a few minutes longer.

**Spec ref:** `OpenAstroAra.Server/Services/MeridianFlipPolicy.cs` (`FlipReversesDec`), `Services/MeridianFlipExecutor.cs` (`MustCalibrateAfterFlip`, `LearnDecDirection`), `Services/EquipmentIdentityReconciler.cs` (`Invalidate`), `OpenAstroAra.Equipment/Equipment/MyGuider/PHD2/PHD2Guider.Calibration.cs` (`SetFlipReversesDecAsync`).

**Related:** #1589; tests `MeridianFlipExecutorTest`, `MeridianFlipGuiderEndToEndTest`, `GuiderAdvancedFakeIntegrationTest`, `EquipmentIdentityReconcilerTest`.

---

## 2026-12-03 — Start refuses a plan that moves an unverified mount (`mount-position-unverified`); a run with a failed step says why: `reason_code` `instruction_failed` and `run_failed`

**Endpoint(s) or area:** `POST /api/v1/sequences/{id}/start` gains a 409 (the ADR 0022 `mount-position-unverified` refusal). `GET /api/v1/sequences/{id}/state` and WS `sequence.complete` and `sequence.failed`: `reason_code` gains `instruction_failed` and `run_failed`. Both are set only at the end of the run, after the last `sequence.progress` (progress is sealed before the terminal event), so `sequence.progress` never carries them. No new routes, keys or events (ADR 0009 rule 1); the generated `openapi.yaml` does not change (Start already declares a 409).

**Decision:** Start answers 409 `application/problem+json` with `reason` `mount-position-unverified` and the extension `position_unverified_reason` (`at_home_on_connect`, `pose_jump_on_reconnect`, `at_home_without_command`, `pose_jump_in_session`, `stop_unconfirmed`, or `not_read_yet` before the session's first position read) when all of these hold: no run of the sequence is under way (a Start on a run that is running, paused or aborting still gets its 202, so a second press or a retry with the same `Idempotency-Key` whose first reply was lost is answered as before), a mount is connected and its position is unverified, and the stored plan moves the mount. "Moves the mount" is an enabled go-to (RA/Dec or Alt/Az), Center and Rotate, park or Find Home, or a meridian flip or drift re-centre trigger; a disabled step does not count, and a plan that does not load does not count (its run fails with `run_failed` below). The answer is the one a GoTo gets now (2026-11-19 #2070 entry), worded for the mount's real Home capability (its Alpaca `CanFindHome` and the driver's `findhomeissensorsearch`): `detail` says to press Home, or to run the mount's own zero search when it has no Home in Ara. The Bahtinov 409 and the no-disk 409 (`store_unavailable`, now `storage-unavailable` or `storage-full`) are checked first; the pose is checked before the plan is read, so a trusted or disconnected mount never loads it. A finished run (Completed, Failed or Stopped) holds no slot, so a second Start after it is checked like a first one. The run state is read before the run starts, not atomically with it: if a running run ends in that short gap, the new run starts unchecked, and a go-to it makes is refused mid-run with its reason (as above). The app words the refusal from `reason` in its language (`refusalMountPositionUnverified`, en and pt-BR). The end-of-session auto-flats run does not go through the endpoint and is not checked.

A run whose step, trigger or condition failed ends with `reason_code` `instruction_failed` and `reason_text` "A step failed in <target>: <the step's error>" (a trigger or condition: "A step failed in <target> (<its kind>): <error>"), plus " N steps failed in all." when more than one failed. It is set on a Completed run (NINA's error behaviour went on past the failure) and on a Failed run that had a failed step; it wins over `target_skipped`. A Failed run with no failed step gets `run_failed`, with one of three texts: "The run stopped on an error: <error>" when the engine failed the run; "The plan could not be loaded: <error>" when reading the stored plan threw (a store or disk fault); "The plan could not be loaded. Open it, check it and save it again." when the plan is gone (deleted, or no sequence store) or its stored body does not load. A plan that fails to load emits `sequence.failed` with no `sequence.progress` before it. A Stopped run (Stop or Abort, even after a step failed) carries no reason. Each distinct failure text also posts one error notification (category Sequence, title "A plan step failed", tied to the sequence id).

**Reasoning:** on the rig (2026-12-03) Start was pressed with the mount's position unverified (it reported Home as soon as it connected). The run started, its first go-to was refused, the error behaviour skipped the only target and the run read "Completed" with no reason anywhere. NINA asks "start anyway?" over `Validate()` issues; here every go-to, park and Find Home of the run would be refused, so Start refuses instead, as the no-disk check (2026-10-16) and Polar Align's start do. A run already under way answers first because the check is about a run that would begin now: a refusal there would read as if the running run never started.

**Compatibility:** an older client shows the Start refusal by its `detail` sentence (the same as a refused GoTo); an older client branching on `reason_code` sees an unknown code and shows `reason_text` as-is (Standard Mode's run sheet and the Plan pill show it in the amber "Run skipped" style). An older rig never sends the 409 or the two codes: its run starts and its go-to is refused mid-run, as before. App and rig need not update together (ADR 0015 is not affected). Breaking for a script that starts a plan which moves the mount without restoring the position first: it now gets the 409.

**Spec ref:** `OpenAstroAra.Server/Endpoints/SequenceEndpoints.cs` (`StartSequenceAsync`, `RunIsLiveAsync`), `Services/IMountMotionControl.cs` (`PositionUnverifiedRefusalAsync`), `Services/TelescopeService.PoseTrust.cs`, `Services/ISequenceServices.cs` (`PlanMovesMountAsync`), `Services/SequencerService.cs` (`MovesMount`, `FailedStepsReason`, `SetReason`), `Contracts/SequenceDtos.cs` (`SequenceRunStateDto.ReasonCode`); client `lib/state/simple_run_state.dart`, `lib/services/refusal.dart`.

**Related:** #2070, #1596, #1747, #2173, #1374, ADR 0022; tests `SequenceStartMountGuardTest`, `SequencerServiceTest` (`A_run_whose_go_to_is_refused_ends_with_the_refusal_as_its_reason`, `A_failed_trigger_is_the_run_s_reason_and_posts_a_notification`, `A_run_the_engine_fails_says_the_error_as_its_reason`, `A_plan_that_does_not_load_fails_with_a_reason`), `TelescopePositionUnverifiedTest.Run_start_gets_the_go_to_refusal_that_names_Home`.

---

## 2026-12-15 — Polar Align waits to see the mount stand still after a turn (#2067)

**Endpoint(s) or area:** when `polar_align.error` `slew_failed` and `mount_did_not_stop` are sent; `slew_failed` gains an optional `cause` (string). No new routes, reasons or events; `openapi.yaml` does not change. Supersedes, in the 2026-11-24 entry on the start from Home, "then a fixed 2.5 s settle. No mount reading is taken during or after a turn" for what comes after the turn.

**Decision:** after a turn's MoveAxis 0 the daemon waits until two fresh readings say not slewing and the same place, after a stop the mount took. Where the driver stamps its state (ASCOM DeviceState `TimeStamp`) the two must be different samples of the mount, 1.5 s apart, inside the settle: at least 2.5 s pass between the last stop and the next frame, and the check runs in that time, so nothing is added after a check that took longer. A driver that gives no stamp may answer from an old poll: its readings must be 4.5 s apart, so each turn takes 2 s longer. One that repeats an old position for longer than that can still hide a motor whose stop was lost: that motor runs on until the photos after the turn, which do not solve while it turns, end the run. It sends the stop again until the mount took one (right after one that got no answer within 3 s, 2 s after one it refused), and from then on when a reading shows the mount turning, or when nobody can see it (two readings in a row failed, or no new sample of the mount came in for 6 s), at most every 2 s. The stops and the readings do not wait for each other. A late or failed reading is read again; where a reading takes over 1.5 s, the one after the first quiet reading is asked for 2 s later, so that it can confirm the stop. A driver with no such state is asked for its properties all at once; one with no stamp in its state is asked for nothing more. A mount that still says slewing after 6 s at one place is taken as still, with a warning in the log. For 30 s after AlpacaBridge 5 or 6 connects an iOptron mount it serves the position it read at the connect, each time with a new stamp, and drops Slewing as soon as the stop went out: in that time a stop that the mount never carried out looks like a mount that stands still. So no turn and no Find Home starts while the mount's connection is under 35 s old, whatever the mount or driver: see the 2026-12-27 entry. AlpacaBridge 7.0 does not do this. A mount still turning after three stops, not seen still within 25 s of the first stop, that took no stop within 8 s, or that the daemon connected to anew since the turn began, ends the run with no frame taken: `slew_failed` when the run's exit confirms its own stop, `mount_did_not_stop` with the cut-the-power sentence when it cannot. `cause` names which failure of a turn a `slew_failed` is, so that the app words it in its own language: `kept_turning`, `not_seen_still`, `connection_lost` (the mount took no stop within 8 s, or a new connection), `motor_no_answer` (a motor start or lease renewal) or `mount_not_answering` (an earlier command is still open when a turn or Find Home is due); `mount_reconnecting` is in the 2026-12-27 entry. It is left out for the other failures, whose `message` is shown as sent, and on `mount_did_not_stop`. A motor command that is still on its way when the next turn or Find Home is due is waited for first, and after one that ended with no answer a newer stop must be answered, all within 25 s: the client giving up on a command does not take it back. A Stop and a takeover (inside its 9 s) wait for one on its way too, but send no such extra stop: there it can still land late. A driver may ask the mount about ten times for one state and stamp it with the time of its answer (the iOptron driver of AlpacaBridge before 7.0 does): on a slow mount such a state takes 8 to 15 s. Once one took over 3 s, or a refresh of the mount did (it asks about as much), the daemon asks such a driver only for RA, Dec, Slewing and the pier side, until the next connect. It puts no stamp of its own on them, so they must be 4.5 s apart as from a driver that gives none; they do go on from a stamped sample of the same check. The driver is told by what it does, never by its name: after a refresh of the mount that took under 1 s the daemon asks for five states one after the other, 10 ms apart, and each must bear a stamp newer than the last one's, all within 0.3 s. A driver that answers from a poll gives one poll's stamp to more than one of them. Five that took longer say nothing, as on a slow link a poll may fall into each request; two such looks must agree, and after ten the daemon gives up. A stamp seen twice, a missing one, or one seen twice in a later state settles that the driver polls, until the next connect: its state is waited for however long it takes, as its stamp may say that it is an old one. A driver whose stamp was never learnt is read by its whole state too. So a mount that needs up to about 1 s for each reply is carried when its driver was once quick on this connection (AlpacaBridge 5 and 6 answer from what they hold for 30 s after they connect the mount). Above that, or never quick, a healthy mount can still end `slew_failed` or `mount_did_not_stop`. The run's exit uses the same check: 12 s for a reading, and 20 s from the end of its first round of stops, whatever the readings say (before that, up to 8 s for a mount that is not connected). It sends a stop again on the same rules, each time with an AbortSlew, and answers `mount_did_not_stop` sooner only when two new samples in a row show the mount moving on after three rounds (the fourth round waits up to 2 s longer for the second sample, as a driver may take one a second only). A reading that takes over 12 s never counts, so on a link that is always that slow a healthy stop ends `mount_did_not_stop` too. One check ends a run: `stop` waits for the run's own and starts one only when the run is stuck elsewhere. `stop` therefore answers after 70 s at most (47.25 s before), and the app waits up to 80 s. A motor start or lease renewal that gets no answer within 10 s is followed by a stop and ends the run `slew_failed`. The telescope service gives each MoveAxis 0 and AbortSlew 8 s, and a motor start 100 s, and does not repeat one that timed out (the Alpaca client gave each 100 s and a second try); only a refused connection, on which nothing was sent, is tried once more. A Stop Mount, or any other stop but Polar Align's own, whose AbortSlew fails is told as failed after those 8 s, and the daemon sends it again 1.5 s after it failed while the mount carries out a GoTo, Park or Find Home: it ends when the mount takes an AbortSlew or a newer move, is parked, or is seen standing still: at one place and not slewing for 12 s without a break, and not in the first 35 s of a connection. One `Slewing` = false is no proof: a driver says so before a slew begins and in the pause of a Find Home. This takes one more reading at each refresh, only while the stop is owed. When a motor of the direction pad may run too, its own MoveAxis 0 is sent again as well, right behind an AbortSlew that failed; it goes out alone only while Ara has sent the mount no GoTo, Park or Find Home since it started. A start can reach the mount long after the stops sent behind it: when it ends, answered or not, the axis is stopped again if a stop was sent since, and also when it got no answer or failed with an error that is no refusal (a bridge reports an answer of the mount that it lost as a plain driver error; invalid value, not implemented, parked, invalid operation, not connected and slaved are refusals); not when a newer start of that axis was sent. A disconnect does not cut that call short; the stop then goes out on the same client, which connects the driver for it and disconnects it again when the driver refuses the stop as not connected (AlpacaBridge 5.0.2). Of the daemon's connections to one mount, a session or such a short one, only the last to end sends `Connected=false`: a session the user opened meanwhile stays connected. While the mount is not connected such a stop is sent again for 30 s after the start ended; one still owed then goes out on the next connection to that mount. The same holds for every stop that the mount never took, also an AbortSlew, when the user disconnects or removes the mount or connects another one, and the AbortSlew sent for that fails too. It is dropped when the user connects that mount again more than 5 minutes later: whatever moves the mount by then is somebody's newer move. A removal that is refused (409) changes nothing. What is owed is kept per mount: none of it goes to another mount that was connected since. A driver that answers the start and then its stop as done, and carries the start out after that stop, leaves a motor on that the daemon does not stop: AlpacaBridge 5.0.2, 6.0.1 and 7.0 beta 2 did not do that on a bench with a dead and a slow link, and the motor lease of AlpacaBridge 7.0 (action `moveaxislease`), which the daemon does not use yet, would end it. The lease of a start with no answer yet runs out 8 s later than usual. A stop the mount did not take on an axis Ara started (the lease's, the pad's or an AbortSlew) is sent again 1.5 s after it failed, until one is taken or a newer start of that axis goes out (a start the driver refuses or supersedes changes nothing: the lease or the owed stop stays). Before a GoTo, Park or Find Home goes out, each axis Ara may have left running gets its MoveAxis 0, and the move waits for the answer, as a routine turn waits for one on its way. Both also wait for an AbortSlew that is still on its way (a Stop Mount whose answer hangs, or the one of a disconnect), so that it cannot end the newer move. The move itself changes no lease and no owed stop, so a stop the mount did not take, or one for a start that lands later, goes out under the move; a driver that takes MoveAxis 0 as a stop of everything may then end the move. A Stop Mount, an Emergency Stop or any other stop that comes while a GoTo, Park or Find Home waits or turns tracking on drops that move before it is sent (a plan's step then fails with no equipment fault, and tracking is as the stop left it). One that comes while the move itself is on its way is sent to the mount again after it, for a park and a Find Home too, unless the mount took a newer move since: one that failed does not count, and while one is on its way the second stop waits for it. That second AbortSlew, and the flip watchdog's, is sent again 1.5 s after it failed, until the mount takes an AbortSlew or a newer move (a parked mount, or a driver with no AbortSlew, ends it). Where the daemon's cached state does not say what the routine waits for (tracking on, or off and not slewing), it asks the driver for Tracking and Slewing, so a slow refresh no longer ends a run `tracking_off` or `tracking_not_off`. The flip watchdog's stop is counted before the park that follows it, and that park waits for it.

**Reasoning:** the motor's lease ends before the stop goes out, so a stop that was lost or hung had no backup, and a turn up to 3 times too long passes the fit. NINA waits while the mount reports Slewing. The place is compared as well because a driver need not report Slewing for a MoveAxis. The sample's time counts because AlpacaBridge goes on serving its last state for seconds while the link to the mount stalls. Only the change between readings counts, not where the mount says it is, its Dec or its pier side: those checks failed 15 of 15 rig runs.

**Compatibility:** an older client shows both reasons as before, and the English `message` of a `slew_failed`; a newer client shows that `message` when an older daemon sends no `cause`. An older client waits 60 s for `stop` and `complete`: in the worst case (70 s) it reports that Stop failed while the daemon still stops the mount.

**Spec ref:** `Services/PolarAlignService.Turn.cs` (`StopTurnAsync`), `Services/PolarAlignService.StopCheck.cs` (`WatchUntilStillAsync`, `StillWatch`), `Services/PolarAlignService.MountStop.cs` (`StopCommandAsync`, `MayMoveAfterLateCommandsAsync`, `RunEnd.ConfirmStopAsync`), `Services/TelescopeService.FreshReads.cs` (`ReadOneState`, `ReadTrackingNowAsync`), `Services/MountStateReader.cs`, `Services/MoveAxisLease.cs`, `Services/TelescopeService.cs` (`CheckLeases`, `OweStop`, `OweLostStop`, `SendMotion`, `StopAgainIfOvertaken`), `Services/PolarAlignService.cs` (`FailRoutineAsync`).

**Related:** #2067, #2192, ADR 0024 rules 3 to 5; tests `PolarAlignServiceTest` (`PolarAlignServiceTest.TurnStop.cs`, `PolarAlignServiceTest.SlowDriver.cs`), `TelescopeMoveAxisLeaseTest`, `TelescopeOwedStopTest`.

---

## 2026-12-16 — A notification names its condition, and `notification.posted` tells open apps about a new one (#1846)

**Endpoint(s) or area:** `GET /api/v1/notifications` (two existing fields get more values) and the WS event `notification.posted`. No new routes or keys; `openapi.yaml` does not change.

**Decision:** a notification about a condition carries `related_entity_type` `condition` and the condition's id in `related_entity_id`: `mount.meridian_limit`, `mount.clearance_limit`, `fault.<device type>` (`fault.camera`, `fault.telescope`, `fault.guider`; a flat panel's cover and light are both `fault.covercalibrator`), `guider.link`, `guider.calibration.failed`, `filter_wheel.manual_swap`, `dew_formation`, `storage.disk_space`, `safety.unsafe` and `safety.emergency_stop`. Of two notifications with the same id the newer one says how the condition stands; an `info` one means it is over ("Camera recovered"). A device that is back while its run is still paused is a `warning`, not an `info`. A notification that a later one must not replace carries no condition: what a fault cost the night ("Sequence aborted, mount NOT parked", a skipped target, repeated failures) stands until the user closes it, also when the device comes back. `notification.posted` `{ id, severity }` goes out after the notification is stored; `severity` is the stored one, after the unattended-hours rise. It is best effort: a fault in it never loses the notification, and clients keep their poll.

**Reasoning:** Simple Mode shows the rig's warnings as messages and already shows some conditions from live events. To show none twice it has to know what a notification is about, and its title is English text that may change. The event is there because the list was read once a minute, which is late for "unsafe" or "camera lost".

**Compatibility:** older clients use only `related_entity_type` `sequence` and ignore the rest. "Guider reconnected automatically" is `info` now (was `critical`), like every other recovery, so it no longer goes to push channels. The guider's unattended-recovery notifications had `related_entity_type` `guider` with no id; they are now `condition` / `guider.link`. Against an older rig a client gets no ids and no event: it tells notifications apart by title and text and finds them at its poll.

**Spec ref:** `OpenAstroAra.Server/Contracts/NotificationConditions.cs`, `Contracts/WsEvents/NotificationPayloads.cs`, `Services/SqliteNotificationService.cs` (`AnnounceQuietlyAsync`).

**Related:** #1846, ADR 0021; tests `SqliteNotificationServiceCreateAsyncTest`, `FaultReactionServiceTest` (`Each_notice_of_a_fault_names_its_device`, `A_run_aborted_with_a_failed_park_still_stands_after_the_mount_is_readopted`, `A_device_that_is_back_without_its_run_says_the_run_is_still_paused`).

---

## 2026-12-16 — The meridian stop also posts a notification (#2044, #1846)

**Endpoint(s) or area:** `GET /api/v1/notifications` gains a notification when `MeridianStopWatch` stops the mount. `telescope.limit_reached` does not change. No new routes, keys or events; `openapi.yaml` does not change.

**Decision:** each stop posts one `critical` notification of category `safety` with `related_entity_id` `mount.meridian_limit`. Its title is "Meridian limit reached: tracking stopped", or "Meridian limit reached: the mount did NOT stop tracking" when the mount did not take the command. Its message is the event's `detail`, and after a real stop what to do next: slew to another target before tracking goes back on (while a plan waits, the advice changed on 2026-12-29, #2344). It is posted after `telescope.limit_reached`, also when that event fails. The repeated stop commands to a mount that still tracks post nothing more.

**Reasoning:** the event reaches only an app that is open on a live link, and Standard Mode showed nothing for it: a user found tracking off with no reason anywhere. The clearance limit already posted a notification.

**Compatibility:** an older client shows it in the bell's list like any other. Push channels (Pushover, Telegram) forward it.

**Spec ref:** `OpenAstroAra.Server/Services/MeridianStopWatch.cs` (`NotifyQuietlyAsync`).

**Related:** #2044, #1846; tests `MeridianStopWatchTest`.

---

## 2026-12-16 — End Night takes the person's choice for the mount, and can restart the host: `mount`, `restart_host`, `host_actions`, the `stopped` state (#1901)

**Endpoint(s) or area:** `POST /api/v1/end-night` gains the optional body fields `mount` (`leave`, `home` or `park`) and `restart_host` (default false), and a 400 for an unknown `mount`. `GET /api/v1/end-night/status` (and the answer to start and cancel) gains `mount`, `restart_host` and `host_actions`. New state `stopped`, new steps `stop_tracking` and `host_restart`, new refusals `host-action-unavailable` and `host-busy` (409). `end_night.progress` keeps its payload. The app's Shut down button (both looks) is slice 3.

**Decision:** a bare `POST` does what it did: Home, park, then the host poweroff. With `mount` the mount makes no other move than the chosen one, and never one nobody chose. The steps are then `abort_run` (also ends every other routine on the rig), `stop_guiding`, `find_home` (only with `home`) or `park_mount` (only with `park`), `stop_tracking`, `disconnect_devices`, `warm_cooler`, `disconnect_camera`, `notify` and the host step. `stop_tracking` sends no move: it aborts a slew under way, switches tracking off and is `done` only when the mount itself then reads as not tracking, from after the write's grace window (a driver can echo the value it was just given). A parked mount that does not track counts. With no mount chosen, or one the person disconnected, the step is `skipped` and the action goes on; a mount Ara lost contact with (`error`, `connecting`) fails it. When the chosen move fails, the mount cannot make it, or tracking is not confirmed off within 60 s, the action ends there with state `stopped`: the later steps do not run, so the camera keeps its cooling, the host stays on, and a `critical` notification says why. Just before the host step the daemon looks at the mount again and stops tracking again if something turned it on; when that fails, when someone started a plan meanwhile, when systemd refuses the host step, or when the safety or a fault park ends the action, the state is `stopped` too. With `restart_host` the last step is `host_restart` in place of `host_poweroff`, and `shut_down_host` is not read. `host_actions` lists what this host can do at the end, `shut_down` and `restart`: each only where the package's helper unit for it is installed. A start that asks for one that is missing (with `mount`, or with `restart_host`) is refused with `host-action-unavailable` before anything runs. The same starts are refused with `host-busy` while a pushed update installs or the drive helper runs (a format, a check, a mount); either one found at the last step, after the warm-up, ends the action as `stopped`. A mount lost after its tracking was confirmed off does not keep the host on. A warm-up that failed, or that a refused ramp step cut short, makes `warm_cooler` `failed`, also for a bare `POST`, and so does a camera in state `error` or `connecting`, which may still be cold, and the action goes on. An Emergency Stop ends the action before its next step from the moment it is pressed, not only once its ladder reaches End Night.

**Reasoning:** the maintainer's rule is that the mount never moves unless the person chose it for that time, and End Night always sent it Home and parked it. Going on past a mount that is not at rest would warm the camera for 20 minutes and then leave the host on anyway; ending at once lets the person act. The restart is a second fixed root-owned unit, `openastroara-reboot.service`, in the shape of the poweroff one (ADR 0017).

**Compatibility:** an older daemon ignores `mount` and would move the mount, so a client starts with `mount` only when the status has `host_actions`, and offers only what it lists. An older client never sends the new fields; it sees a state, two step ids or a refusal it does not know only when a newer client started the action.

**Spec ref:** `OpenAstroAra.Server/Services/EndNightService.cs`, `Services/ShutdownLadder.cs` (`StopTrackingAsync`, `SendHomeAsync`, `ParkMountAsync`, `MountStillAtRest`), `Services/HostPoweroffStarter.cs`, `Contracts/EndNightDtos.cs`, `packaging/debian/etc/systemd/system/openastroara-reboot.service`, `packaging/debian/usr/share/polkit-1/rules.d/50-openastroara-reboot.rules`.

**Related:** #1901, ADR 0009, ADR 0014, ADR 0017, ADR 0022, ADR 0025; tests `EndNightServiceTest`, `HostPoweroffStarterTest`, `scripts/tests/test_polkit_rules.py`.

---

## 2026-12-17 — After a boot the daemon waits for a device that does not answer yet: `waiting_for_device` (#1901)

**Endpoint(s) or area:** every equipment status answer gains the optional boolean `waiting_for_device` (default false), beside `state`: `GET /api/v1/equipment/{camera|telescope|focuser|filterwheel|rotator|dome|observingconditions|safetymonitor|flatdevice|guider}` and each entry of `GET /api/v1/equipment/switch`.

**Decision:** the connect on boot (a remembered device whose connect-on-boot toggle is on) no longer gives up after one try. `waiting_for_device` is true from the moment the first try failed until the wait is over. `state` stays `error` all that time, also during a try, so a client shows the wait from this field and not from `state`. The daemon tries one time at a time for each device, with a pause of 10 s between two tries for the first 5 minutes, then 1 minute, and 5 minutes after half an hour. The wait is over, and the field false, when the device connected; when anyone connects, reconnects or disconnects it or connects another device of its type; when its connect-on-boot toggle goes off; and when its remembered record is removed (seen at once during a try, else before the next one). The last two end like a disconnect: `state` is `disconnected`, and a try under way connects nothing any more. The existing connect and reconnect routes work during the wait and take the device over: `state` is `connecting` and then the ordinary result, and Ara does not go on by itself after a connect that failed. A connect that comes while a try runs is sent when that try fails, so there are never two searches side by side. A switch box remembered at two addresses is looked for at each in turn. No try goes out while End Night runs or while the computer goes down. A try only connects: it never moves, unparks or homes the mount and never turns tracking on. A device lost after it was connected is not waited for here: that stays with the fault reaction (`equipment.fault`). The WebSocket events keep their shape: `equipment.state_changed` fires for each change of `state`, so for the first failure and for the end of the wait, and not for the tries between.

**Reasoning:** a mount that joins the rig's own Wi-Fi comes up to two minutes after a restart of the computer. The bridge's search had ended by then, and the mount stayed away until someone pressed Connect. The pauses grow because a search costs: one for a Bluetooth device that is off takes the radio for 30 s.

**Compatibility:** an older client ignores the field and shows one failed connect, as before, until the device connects; its Connect works as always; a newer client with an older daemon reads no field, which is false. The equipment answers are not in `openapi.yaml` (it lists the routes without response shapes), so that file does not change.

**Spec ref:** `OpenAstroAra.Server/Services/EquipmentAutoConnectService.cs`, `Services/DeviceLifecycle.cs` (`IBootConnect`), `Services/GuiderService.BootConnect.cs`, `Contracts/EquipmentDtos.cs`.

**Related:** #1901, ADR 0011, ADR 0025; tests `EquipmentBootWaitTest`, `CleanReadGateTest`, `GuiderHostGatingTest`.

---

## 2026-12-17 — A device that stops answering because the computer goes down is no fault, and the daemon stops at once (#1901)

**Endpoint(s) or area:** the WebSocket events `equipment.fault` and `equipment.fault_action_taken`, the notifications and the fault log during a power off, a restart or a stop of the daemon; `GET /api/v1/ws` when the daemon stops. No new field.

**Decision:** from the moment End Night asks for the power off or the restart, and from the moment the daemon itself is told to stop, a lost device raises no `equipment.fault`, no notification and no fault-log row, and nothing reacts to it: no guider restart, no reconnect ladder, no abort and no park. A ladder that was already under way stands still. When the power step fails, or when the daemon still runs one minute after it, this is over: the faults held back go out then, and a ladder goes on. A loss is not sent when the device is connected again by then, or when the person disconnected it or connected another. The daemon closes every WebSocket about one second after it is told to stop; before, one open client held the stop for 30 s.

**Compatibility:** a client sees the link drop some 30 s sooner after `host_poweroff` or `host_restart` went to `running`. It has to take that as the computer going down, as before.

**Spec ref:** `OpenAstroAra.Server/Services/HostGoingDown.cs`, `Services/EquipmentFaultHub.cs`, `Services/FaultReactionService.cs`, `Services/GuiderRecoveryCoordinator.cs`, `Endpoints/WebSocketEndpoints.cs`.

**Related:** #1901, ADR 0017, ADR 0020; tests `HostGoingDownTest`, `FaultReactionServiceTest`, `EndNightServiceTest`, `ApiHardeningHostTest`.

---

## 2026-12-18 — The mount's Alt/Az and pier side on the runtime; the Guiding step and Center refuse an unverified position up front

**Endpoint(s) or area:** `GET /api/v1/equipment/telescope` (the runtime), `POST /api/v1/equipment/guider/tuning/start`, `POST /api/v1/platesolve/center`.

**Decision:** the telescope runtime gains `altitude_degrees` and `azimuth_degrees` (degrees, azimuth from north through east), worked out from the mount's RA/Dec, the profile's site and the daemon's clock (null without a site, latitude and longitude both 0, or without a position), and `side_of_pier` (`east` | `west`, null when the mount cannot say; the SideOfPier the refresh already reads). The app shows them in the "Is the mount at Home?" question. While the mount's position is unverified, Guiding step Start (with `move_confirmed`) and Center answer 409 with `reason` `mount-position-unverified` and its `position_unverified_reason`, the answer a GoTo gets now, before anything starts; before, the Guiding step started and failed in its move with an English sentence, and Center queued a job that failed in its GoTo. A declared Refusal thrown by a guider live action now reaches the refusal handler with its `reason`, instead of a plain 409.

**Compatibility:** new optional fields; an older client ignores them. An older client shows the refusal's `detail` for the two new 409s. The equipment answers are not in `openapi.yaml`, so that file does not change.

**Spec ref:** `OpenAstroAra.Server/Contracts/EquipmentDtos.cs`, `Services/TelescopeService.cs`, `Services/GuidingTuneService.cs`, `Endpoints/EquipmentEndpoints.cs`, `Endpoints/PlateSolveEndpoints.cs`.

**Related:** ADR 0022, ADR 0026; tests `TelescopePositionUnverifiedTest`, `GuidingTuneServiceTest`, `CenteringEndpointTest`.

---

## 2026-12-19 — The Guiding step's routes, guide darks, Polar Align precision and "from here", the night's guiding on Stats, and the guiding settings in new units (#2249)

**Endpoint(s) or area:** `GET /api/v1/equipment/guider/tuning`, `POST /api/v1/equipment/guider/tuning/{start,stop,undo}`; `GET /api/v1/equipment/guider/guide-darks`, `GET /api/v1/equipment/guider/guide-darks/match`, `POST /api/v1/equipment/guider/guide-darks/{build,continue,stop}`; `POST /api/v1/equipment/polaralign/start` (`mode` query), `POST /api/v1/equipment/polaralign/precision`; `GET /api/v1/stats/guiding-night`; the frame record's `guiding`; the profile sections `phd2`, `polar_align` and the calibration state.

**Decision:**
- **The Guiding step** is one daemon job with its own routes beside the guider's: `tuning/start` (body `move_confirmed`, which must be true because the step moves the mount, and `assistant`) runs the move, the guide-rate and binning check, calibration, the Guiding Assistant and the guided check; `GET tuning` is its state (`GuidingTuneDto`: the spot, the checks, what it set); `stop` ends it; `undo` puts back what it set on its own. It is a job and not a client sequence because it must keep running and set the guider's settings with no app open, and Undo needs the daemon to hold the values it replaced.
- **Guide darks** get routes of their own because the daemon builds them (it caps the scope or asks for it, and stops on light) and is the one that must refuse a binning or exposure switch with no matching dark: `match` answers that question for one binning and exposure, `build`, `continue` and `stop` drive the build, and `GET` lists what exists (`GuideDarksRecordDto`, stored in the profile's calibration state). *(Extended on 2026-12-26: the choice of exposures and binning, and the one build behind `darklibrary/build` too.)*
- **Polar Align** takes `mode=home|here` on `start` (a start with none uses the profile's `start_mode`, the last start's choice): `here` starts wherever the scope points, for a site with no view of the pole, and is refused up front with `polar-align-not-safe-here` (409) when even the narrowest planned turn would go under the horizon, past the clearance limit or lift the counterweight above level. `precision` (body `count`, 2–5, null = 3) repeats the verify measurement so a person can see the result's real spread; the status carries `precision`, `last_precision`, `start_mode` and the drift cross-check.
- **Stats** gains `GET /stats/guiding-night`: tonight's "Ara tunes guiding" changes and the lights whose guiding or star stretch was far above the night's median. A light frame's record carries `guiding` (`FrameGuidingDto`), the numbers behind it, measured while that frame was exposed.
- **Profile settings, renamed where their meaning changed.** `phd2.dither_pixels` (guide-camera pixels) became `phd2.dither_main_px` (main-camera pixels, what moves between frames; the daemon converts it with both image scales), and `phd2.settle_pixels` became `phd2.settle_arcsec` (arc-seconds, the same on any guide scope). `polar_align.seed_rotation_deg` (each of the two turns) became `polar_align.turn_spread_deg` (the total spread, two turns of half of it, 60° by default, clamped to 20–90°). The keys are new names, not the old keys with a new unit, so an old number is never read with the new meaning: 5 guide pixels is not 5 main-camera pixels, and a stored 10° turn would be a 10° spread that the clamp lifts to 20°. `phd2.force_calibration_each_session` is removed: guiding now calibrates once a night and again only when the guide optics, camera or the mount's pier-side behaviour call for it, so the switch had nothing left to force. New: `polar_align.start_mode` (`home` | `here`), `guider_advanced.guide_camera_fixed_pattern_noise` and `guider_advanced.ara_tunes_guiding`, and the calibration state's `guider_calibration`, `guiding_assistant` and `guide_darks` records.

**Compatibility:** the new routes and fields are additive; an older client ignores them. The renames are breaking on purpose, as above: a stored or sent `dither_pixels`, `settle_pixels` or `seed_rotation_deg` is ignored and the new key reads as unset. The profile store heals an unset (0 or less) `dither_main_px` or `settle_arcsec` to the daemon's default when it loads or saves the section (the `Phd2` section's heal in `ProfileSections.cs`), so the stored section, `GET /profile/phd2` and a share show what the daemon guides with: `GuidingUnits.DefaultDitherMainPx`, 5 main-camera pixels, and `GuidingUnits.DefaultSettleArcsec`, 1.5″; an unset spread is 60°. The Guiding step's guided check then replaces them with values measured on the rig. An older client's `PUT /profile/phd2` therefore resets the dither and settle tolerance to those defaults. A stored `force_calibration_each_session` is ignored. `openapi.yaml` is regenerated with the new routes (ADR 0002 rule 2).

**Spec ref:** `OpenAstroAra.Server/Contracts/GuidingTuneDtos.cs`, `Contracts/GuideDarksDtos.cs`, `Contracts/EquipmentDtos.cs`, `Contracts/ImageDtos.cs`, `Contracts/StatsDtos.cs`, `Contracts/ProfileDtos.cs`, `Contracts/Refusals/RefusalCatalog.cs`, `Endpoints/EquipmentEndpoints.cs`, `Endpoints/StatsEndpoints.cs`, `Services/StoreBackedProfileService.cs`, `Services/ProfileSections.cs`, `Services/PolarAlignSettingsClamp.cs`, `OpenAstroAra.Equipment/Equipment/MyGuider/PHD2/GuidingUnits.cs`.

**Related:** #2249, ADR 0002, ADR 0020, ADR 0022, ADR 0024; the changelog fragment `changelog.d/checklist-guiding-step.md`.

---

## 2026-12-21 — A connect request with no device is a 400, not a 500

**Endpoint(s) or area:** `POST /api/v1/equipment/{camera,telescope,focuser,filterwheel,rotator,dome,switch,observingconditions,safetymonitor,flatdevice}/connect`.

**Decision:** a body without `device` (`{}` or `{"device":null}`) answers 400 with a problem of type `https://openastro.net/errors/no-device`, and nothing is connected or remembered. Before, the service threw and the answer was a bare 500. The guider's connect takes no device and does not change; `/reconnect` is the route that connects the remembered device without a body.

**Compatibility:** no request that worked before is refused. Ara's own app always sends the device.

**Spec ref:** `OpenAstroAra.Server/Endpoints/EquipmentEndpoints.cs` (`ConnectAndRememberAsync`).

**Related:** tests `ConnectAndRememberTest`, `ConnectWithoutDeviceTest`.

---

## 2026-12-21 — A cooler that stops by itself is switched on again, and a dead one holds the run: `reason_code` `cooler_stopped`

**Endpoint(s) or area:** `GET /api/v1/equipment/camera` (`runtime.cooler_not_responding`), `GET /api/v1/sequences/{id}/state` and every WS `sequence.*` frame (`reason_code`, `reason_text`), WS `equipment.fault_action_taken` for a camera `value_mismatch`.

**Decision:** this replaces "The daemon never re-sends the cooler write" and "notify-only: no pause" of the 2026-11-19 `cooler_not_responding` entry.
- After every exposure abort Ara sends the commanded fan, set-point and cooler-on again.
- A cooler that worked since Ara switched it on and then reads off, or on at no power with a warm sensor, for 5 s is switched on again, at most 3 times 10 s apart, until the set-point is reached again. A cooler that never worked (no 12 V) is not retried. Nothing is sent during an exposure: a retry that falls due in one is sent as soon as it ends, before the next frame, and the exposure time meanwhile does not count toward the minute of `cooler_not_responding`. Nothing is sent once the cooler was switched off (the user, Warm Camera, End Night, the unattended shutdown, Emergency Stop).
- A plan's exposure filed as a light or dark waits until such a cooler runs again and, when it had reached its set-point, until the sensor is within 1 °C of it.
- The mount tracks on meanwhile, so the plan waits in slices of 30 s before the light starts. After each one the triggers and the block's conditions are asked again: a meridian flip that became due runs before the light, and a target that set or a time that ran out ends the block without it. Any other trigger that already ran for this light (an autofocus that failed) is not run again, unless the run was paused meanwhile. Pause, Skip and Stop end the wait at once. The waiting light is the running instruction, and `current_instruction_description` says "Waiting for the camera to cool to -10 °C again" until it is taken. After a pause inside a light's step (cooler, camera or drive) the triggers are asked before the light is taken too. A Take Exposure placed directly in a parallel block, which has no triggers between its items, still waits inside its own step.
- A light or dark that ends with the sensor more than 2 °C above a set-point it had reached is kept and catalogued with the tag `warm sensor`.
- The wait ends the plan step in a pause when the cooler is reported dead, or after 10 min without progress while the cooler has power to spare; Resume then waits again. A cooler at full (or unreadable) power that gets no colder for 2 min lets the plan go on. As long as the sensor gets colder there is no limit. Progress counts from the reading at which the cooler runs again, so a sensor that warmed up while it was stopped can come back first (a Cool Camera step counts the same way). A running cooler that has not reached its set-point yet, a new set-point and a cooler that is off hold nothing up.
- When `cooler_not_responding` is set (after 1 min, as before), an active run is held in `PausedAwaitingUser` with `reason_code` `cooler_stopped` and a plain `reason_text`, and `equipment.fault_action_taken` says `sequence_paused` instead of `notify_only`. Like `tracking_lost`, `cooler_stopped` wins over `meridian` and `meridian_refused`. The user's Resume clears the reason, and the next light or dark tries the cooler again. It then waits for the set-point as above, also when that was never reached before (no 12 V), and also when the user switched the cooler off and on again meanwhile. With no run it stays `notify_only`.
- After that Resume `cooler_not_responding` stays set until the cooler works, so a client can offer the cooler-off all the time: such a cooler can read `cooler_on` false while Ara still counts it as switched on. Both looks show it as on, and its off ends the retries.
- A temperature and power that repeat unchanged during an exposure do not count toward the minute (a ToupTek driver repeats its last reading until the frame ends).

**Reasoning:** 2026-12-21: aborting an exposure on a ToupTek camera took its TEC to 0 % while `CoolerOn` still read true. Ara warned after a minute, did nothing, and a 300 s light started with the sensor at about -2 °C and warming, set-point -10 °C.

**Compatibility:** no new routes, fields or events; an older client shows "Paused · <text>".

**Spec ref:** `Services/CoolerResponseWatch.cs`, `Services/CameraService.CoolerRecovery.cs`, `Services/FaultReactionService.cs` (`HoldRunsForCoolerAsync`), `Services/SequencerService.cs`, `OpenAstroAra.Sequencer/Utility/UserFixablePause.cs`, `OpenAstroAra.Sequencer/Interfaces/IStartsWhenReady.cs`, `OpenAstroAra.Sequencer/Container/ExecutionStrategy/SequentialStrategy.cs`; tests `CoolerRecoveryTest`, `CoolerResponseWatchTest`, `SequentialStrategyReadyTest`.

**Related:** #2076, #1076

---

## 2026-12-22 — Polar Align's live number follows a turning knob: `reading_confirmed`

**Endpoint(s) or area:** WS `polar_align.progress` (new field `reading_confirmed`; `live_samples`, `live_sigma_arcmin`, `steady`) and the same live fields of `GET /api/v1/equipment/polaralign/status`.

**Decision:**
- `reading_confirmed` (bool) is false only while the number shown is one out-of-line reading that the next photo has not confirmed yet, and true in every other case. A client treats a missing field as true and gives no turn advice while it is false.
- The number is the mean of up to 8 readings while they agree (each within 2.5 noise σ of the mean). A reading outside that is shown as it is and held out of the mean; a second one in a row on the same side starts the mean again from itself. `live_samples` is 1 in both cases.
- In Single mode each frame shows its own reading.
- `steady` needs at least 5 readings, a noise of at most 0.25′, no drift over 0.5′ across the readings averaged and no held reading. A live frame that does not solve ends it on the status; the number stays.
- `live_sigma_arcmin` is a number from the first live reading on (null before it).
- A live frame is read at the middle of its exposure, against where the scope stood when the mount's tracking-off command returned.
- The wait for a guide-camera frame is its exposure and 31 s more (it was 31 s for every exposure).
- The number no longer comes from a small-turn formula. It is exact (perfect solves, a rigid mount) for turns of up to a degree on each knob with the camera up to 75° high and |cos ψ| at least 0.1. Higher up, or with |cos ψ| under 0.1, a big turn can carry the camera past the highest point of its path and be read as another turn that gives the same photo, tens of arcminutes off; solve noise also counts for more as a turn nears that point. No caution is sent for a camera near the zenith.
- `readout_caution: "altitude_weak"` keeps its 0.2 limit, with ψ now counted from the mount axis's azimuth, not the pole's; under |cos ψ| 0.1 a small altitude turn is still held back until it stands out from solve noise, and under 0.05 an altitude turn is misread whatever its size: the altitude reading is short or even goes the wrong way, and the azimuth reading is wrong with it.

**Reasoning:** 2026-12-21: the plain 8-reading mean showed a number over 1′ from the frame's own reading 34 times in 162 frames, by up to 2.84′, and the solve's time read as a knob turn far from the pole.

**Compatibility:** one additive event field; no status field and no route changes. An older client ignores it.

**Spec ref:** `Services/PolarAlignLiveSmoother.cs`, `Services/PolarAlignService.LiveSmoothing.cs`, `Services/PolarAlignService.Readout.cs`, `Services/PolarAlignService.cs` (`MidExposure`, `CaptureWait`); `Services/PolarAlignGeometry.cs` (`KnobTurns`); tests `PolarAlignLiveSmootherTest`, `PolarAlignLiveReadoutAccuracyTest`, `PolarAlignServiceTest.LiveReadout`.

**Related:** #2072.

---

## 2026-12-22 — The profile's rig setup (settle after a slew, rotator limits, AlpacaBridge address) and the remembered devices, for editing a profile

**Endpoint(s) or area:** new `GET`/`PUT /api/v1/profile/rig-setup` (`RigSetupDto`; `rig_setup` in the profile file), new `GET /api/v1/equipment/remembered`, `GET /api/v1/equipment/discover/{type}` (new query `bridge`), `POST /api/v1/equipment/rotator/move` (two new refusals).

**Decision:**
- One new section with four optional fields, every one null = not set = what Ara did before: `slew_settle_seconds` (0 to 120; null = 5), `rotator_min_angle_deg` with `rotator_max_angle_deg` (mechanical, -360 to 360, both or neither), `alpaca_bridge_address` (`host` or `host:port`, port 6800). Section rules as ADR 0015. A value outside these is a 400 with a sentence; the 200 is the stored value (the address trimmed, blank = null). In a loaded file such a value reads as null.
- The allowed rotator arc runs upward from min to max (350 to 10 is 20°) and must leave out at least 2°. -180 to 180 and 0 to 360 are a 400: they limit nothing.
- With limits every rotator move (this route, a plan, Center and Rotate, flats, the one repeat after a slip) is checked and sent as a mechanical angle. A turn whose short way crosses the left-out angles goes the other way in steps, each sent when the one before it has stopped; a halt, a newer move, a reverse or changed limits end it. Setting limits moves nothing.
- `rotator/move` answers 409 `rotator-out-of-range` (`target_deg`, `min_deg`, `max_deg`, all mechanical) or 409 `rotator-angle-unreadable`, before anything is sent. Without limits neither can happen.
- In a plan: Center and Rotate takes the same framing turned by 180° when that is the allowed or the shorter turn. When neither is allowed the run pauses for the user with the reason, without a second try; flats at the lights' angle do the same. A step set to stop or skip on an error keeps that.
- `equipment/remembered` answers `{ profile_id, devices }`, the devices as `discover` gives them and `connect` takes them, also those that are off. A list that exists and cannot be read is a 500, never an empty list.
- `bridge` on a discovery also asks the AlpacaBridge at that address; without it the profile's address is asked, if it has one. The search's own answer wins for a device both found. A bridge that does not answer adds nothing. An address that is none is a 400.
- Sharing a profile keeps the settle time and drops the rotator limits and the address.

**Reasoning:** a section of its own, because an app that does not know a field of an existing section would clear it with its next PUT. A broadcast does not cross a router, so a typed address has to be asked directly.

**Compatibility:** additive. An older profile file reads all null and an older app never writes the section. A client that does not know the two reasons shows the problem's `detail`.

**Spec ref:** `Services/RigSetupValidator.cs`, `Services/RotatorRange.cs`, `Services/RotatorService.Limits.cs`, `Services/BridgeAddressDiscoveryService.cs`, `Services/EquipmentSelectionStore.cs` (`ReadRememberedAsync`); tests `RotatorRangeTest`, `RotatorLimitsTest`, `RigSetupSectionTest`, `BridgeAddressDiscoveryTest`, `EquipmentSelectionStoreTest`.

**Related:** ADR 0012, ADR 0015, ADR 0022, #1445

---

## 2026-12-24 — A package pushed over the network is refused until the rig's owner allows it

**Endpoint(s) or area:** `POST /api/v1/server/update`, `POST /api/v1/server/update/{id}/apply` (new refusal, 403). `GET /api/v1/server/update/{id}` is unchanged.

**Decision:**
- Both POST routes answer 403 with the `title` token `pushed_updates_off` before they read the body or start anything. The `detail` says how to install by hand and how to switch the routes on.
- The switch is `OPENASTROARA_PUSHED_UPDATE` on the box (`1`, `true` or `yes`; anything else is off), read when the daemon starts. No route changes it: a caller must not be able to allow itself.
- `GET` stays readable with the switch off, so the outcome of an update that installed this daemon can still be read.
- The refusal keeps this family's shape (a Problem whose `title` is the token), like its other refusals.

**Reasoning:** the routes install any package with the right name, as root, for anyone on the rig's network. Ara has no login, and no app was ever built for them.

**Compatibility:** breaking for a tool that pushes packages: it now gets 403 until the owner sets the switch. The routes, bodies and other answers are the same. Installing with `apt` or `dpkg` on the rig does not use them.

**Spec ref:** `Endpoints/ServerUpdateEndpoints.cs`, `Services/ServerUpdateService.cs` (`PushedUpdateSetting`), `Program.cs` (`IsSwitchedOn`), `packaging/debian/etc/openastroara/server.env.example`; tests `ServerUpdateEndpointsTest`, `CompositionRootSmokeTest`; playbook §33.3.

**Related:** #1122, #1167.

---

## 2026-12-24 — The server id stays the same across restarts, and `/server/info` says if it is saved

**Endpoint(s) or area:** `GET /api/v1/server/info` (`ServerInfoDto`) gains `server_uuid_saved` (bool). `server_uuid` keeps its shape and changes its meaning: it was new at every start, and is now the same after a restart or an update.

**Decision:** the id is kept in `server.uuid` in the data folder. `server_uuid_saved` is true only when the next start on this machine gives the same id. It is false when the id could not be written, or when the file is there but cannot be read; the file is then left alone and the id lasts until the next start. It is also false while the board does not show the serial number that the file knows. A damaged file gets a new id. The app remembers an id only when the field is true; without one it finds the rig by its name. An app that remembered a saved id and then reads another one (the file cannot be read, or the daemon went back to an older version) waits for one tap, and goes by the name after it. A backup does not carry the id.

**A copy on a second machine:** the file also holds a hash of the board's serial number and one of `/etc/machine-id`. An id whose board is another board is replaced by a new one, so a copied card or data folder never gives two rigs one id. Where no serial number can be compared (a PC), `/etc/machine-id` decides; it tells a copied data folder, not a copied disk. A card moved to a new board gets a new id too. A copied card or disk also brings the hostname, and needs its own: only the iOS browse and the network search read the id, the other mDNS path goes by the name, and the iOS browse lists one rig per name. The hashes stay in the file: no endpoint, backup or bug report has them.

**Reasoning:** the app matches its last rig on the id where it can read it. An id that will change at the next start must not be remembered, and the app cannot tell the two kinds apart by the value.

**Compatibility:** additive. A client reads a missing field as false (an older daemon) and goes by the name, as above.

**Spec ref:** `OpenAstroAra.Server/ServerIdentityFile.cs`, `client/openastroara_client/lib/services/last_rig_service.dart`; tests `ServerIdentityFileTest`, `CompositionRootSmokeTest`, `BackupRestoreTest`, `BugReportWholeRigTest`, `last_rig_service_test.dart`.

---

## 2026-12-24 — Is the rig busy: `GET /server/busy`, for AlpacaBridge's update helper

**Endpoint(s) or area:** new `GET /api/v1/server/busy` (`ServerBusyDto`); `failed_rungs` of `POST /api/v1/server/emergency-stop` (one new token); the 409 `mount_held` of a GoTo, park and Find Home.

**Decision:**
- Always 200, with `Cache-Control: no-store`. The body is `{"busy":true,"reason":"guiding"}` or `{"busy":false,"reason":null}`, on one line and with no spaces. The text is the contract: the update helper (planned) is a shell script that goes on only when the body holds exactly `"busy":false`, and must read every other answer, and no answer, as busy.
- `reason` is one of `plan`, `exposure`, `guiding`, `calibration`, `polar-align`, `slew`, `tracking`, `other`. When more than one thing runs, it names one of them.
- `plan`: a run that is not terminal, paused included. `exposure`: a camera takes frames (one exposure, autofocus, a focus readout, the rotation readout, the position check, Live View), or a frame is still being saved. `guiding`: the guider guides, is paused or has lost its star, or the Checklist's Guiding step runs. `calibration`: the guider calibrates, guide darks, a dark library or a defect map are built (from the Guiding step or from the calibration screens), or filter offsets are calibrated. `polar-align`: polar alignment. `slew`: the mount slews, or a centering runs. `tracking`: the mount tracks and nothing else runs. `other`: End Night, a storage copy, a storage helper, a package install, and a reading that failed.
- Tracking counts for this route only. No refusal and no wait changes because a mount tracks.
- The answer comes from what the daemon already knows. It asks no device, so a device that is gone cannot hold it up. A connected mount whose last Slewing or Tracking read failed, or that is not read yet, is busy (`other`, when nothing else gives a reason). A mount whose driver does not have these reads is not: it must not hold up updates for good. A mount or guider that is not connected counts as idle, also when Ara lost the connection to it, so the update helper has to check the mount on its own bridge too. A GoTo that was just accepted can take one status read of the mount to show.
- The Guiding step and a guide dark build are now in Rig Occupancy. Emergency Stop ends the Guiding step (`stop_guiding_step` when that fails). It does not end a guide dark build and does not wait for it, as before: the guider has no command to cancel a build. The build goes on, and a cover that Ara closed opens at its end. `POST /equipment/guider/guide-darks/stop` ends it sooner: the library the guider shoots at that moment finishes first, the cover opens after that, and then the call returns. *(Stop superseded on 2026-12-26 by "One guide dark build", #2321.)* A person's GoTo, park and Find Home during the Guiding step get the 409 `mount_held`. A profile switch and a filter-offset calibration are refused, and restart when idle waits, while either runs. Guide darks that only wait for the person's cap do not count.

**Reasoning:** an update stops the daemon and the guider, so it must not start while anything runs. A mount that tracks with the daemon away runs into the pier.

**Compatibility:** the route and the token are additive. A client that sends a GoTo, a park or Find Home during the Guiding step now gets the 409 it already gets during a Center.

**Spec ref:** `Services/RigBusy.cs`, `Services/RigOccupancy.cs` (`RegisterGuidingStep`, `RegisterGuideDarks`), `Services/TelescopeService.cs` (`SlewWhileHoldingAsync`, `MotionReading`), `Services/GuiderService.DarkLibrary.cs` (`CalibrationBuildRunning`); tests `ServerBusyEndpointTest`, `RigBusyTest`, `RigOccupancyTest`, `EquipmentEndpointsSlewTest`, `GuiderServiceDarkLibraryProgressTest`.

**Related:** ADR 0025, ADR 0026

---

## 2026-12-25 — Polar Align says when the mount shifted, measures again on request, and checks with a fourth point

**Endpoint(s) or area:** new `POST /api/v1/equipment/polaralign/remeasure`; `GET /api/v1/equipment/polaralign/status` (`PolarAlignStateDto`), `polar_align.progress`, `polar_align.stage`, `polar_align.checked` and `polar_align.correction`.

**Decision:**
- `readout_caution` gains `mount_shifted`: more than the knobs moved (the RA axis, the tripod or the camera in its holder), so the live numbers count no more. It stands on the status and on each `polar_align.progress` until the axis is measured again. The numbers are still sent while the run adjusts, with `zone` null: they count for nothing. `last_result` is null from the notice on, as the mount no longer stands as an earlier run left it, and `check_result` has no adjust readout to compare with. A run that ends on such a readout leaves no numbers on the status; the caution stays there and says why.
- `POST /polaralign/remeasure` answers 202 while the run adjusts: the mount goes back to where the run began and the `align` measurement is taken again, in the same run. The stage event says `align` with `homing` or `seeding`; `homing` is new in that stage. A second call while it goes there is a 202 that does nothing. Outside the adjust phase it is a 409 Problem. A run from here with no safe turn left answers the refusal `polar-align-not-safe-here` with its `risks`, as Start does, and goes on adjusting.
- The correction's `cause` gains `mount_shifted`. `POST /polaralign/correction/resume` is a 409 while the readout carries the caution; the motors start again with the new measurement. They do not when the user stopped them, or when their Stop was not confirmed at first (`stop_not_confirmed`, sent again after each photo, then `stop_confirmed`): those wait for Resume.
- `check_result` and `polar_align.checked` gain `misfit_arcsec` (number, null with three points) and `turn_not_clean` (bool). The σ holds the misfit.
- The status gains `check_solves_total` (3 or 4), which the stage events already had. It is 4 where the check has room for a fourth point, and goes back to 3 with the first solve when that one took too long.

**Reasoning:** the live readout is worked out from the pointing alone, which cannot tell a knob turn from a turn of the RA axis; the position angle of the same solve can. Three points always lie on one circle, so a mount that gave way during the check could not be seen; four do not.

**Compatibility:** additive. An older app ignores `mount_shifted` and shows the number as before (its checklist keeps the last `zone` it was sent, until it reads the status again), and already reads `check_solves_total` from the stage events. A newer app never gets the caution from an older daemon, so it never offers the route there.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1polaralign~1remeasure`; `Services/PolarAlignShiftWatch.cs`, `Services/PolarAlignService.Shift.cs`, `Services/PolarAlignService.MeasureAgain.cs`, `Services/PolarAlignService.FourthPoint.cs`, `Contracts/EquipmentDtos.cs`; client `lib/state/polar_align/polar_align_state.dart`, `lib/widgets/imaging/polar_flow.dart`; tests `PolarAlignShiftWatchTest`, `PolarAlignFourPointFitTest`, `PolarAlignServiceTest.Shift.cs`, `PolarAlignServiceTest.FourthPoint.cs`; playbook §45.8, §45.11, §45.19.

**Related:** ADR 0022, ADR 0024, #2048, #2072.

---

## 2026-12-25 — End Night: `warm_minutes_left`, and the warm-up ends at the outside temperature (#1901)

**Endpoint(s) or area:** `GET /api/v1/end-night/status` (and the answer to start and cancel) gains the optional field `warm_minutes_left` (integer or null). The step `warm_cooler` can end sooner. `end_night.progress` keeps its payload.

**Decision:**
- `warm_minutes_left` is how many minutes the ramp to +10 °C still takes at the profile's cooling rate, and never more than what is left of the limit of 30 minutes. It is null while no warm-up runs. It is an upper bound: on a night colder than +10 °C the warm-up ends sooner.
- The daemon sends one `end_night.progress` with `step` null and `state` `running` after each step of the ramp, which is once a minute. As before, a client that hears an event about the action itself reads the status again, and finds the new value there.
- `warm_cooler` is `done` once the sensor is as warm as the night: the set-point is 2 °C or more above the sensor, and the sensor got no warmer (by 0.5 °C) for two minutes with the cooler at 1 % power or less. The `detail` sentence then names both temperatures, or one if the camera was that warm from the start. Without a power reading this counts only after the sensor has warmed at all. A failed reading ends nothing. The unattended shutdown (§58.12) uses the same warm-up.

**Reasoning:** a cooler can only cool. On a cold night the set-point climbed on to +10 °C for many minutes after the sensor had reached the outside temperature. The minutes are not in the event, so its declared payload stays as it is.

**Compatibility:** additive. A daemon without the field leaves it out, and a client then shows no time.

**Spec ref:** `OpenAstroAra.Server/Services/ShutdownLadder.cs` (`AsWarmAsTheNight`, `WarmCoolerAsync`), `Services/EndNightService.cs`, `Contracts/EndNightDtos.cs`; tests `EndNightServiceTest`.

**Related:** #1901, #1187, #1210

---

## 2026-12-25 — The guider's guide logs: `GET /equipment/guider/logs` and `/logs/{name}`

**Endpoint(s) or area:** new `GET /api/v1/equipment/guider/logs` (a list of `GuiderLogDto`) and `GET /api/v1/equipment/guider/logs/{name}` (the log as `text/plain`).

**Decision:**
- The list holds the `PHD2_GuideLog_*.txt` files of the guider's log folder (`/var/lib/openastro-guider/PHD2`, the bug report's folder): `name`, `size_bytes`, `modified_utc`, the one written to last first. The guider's debug logs and links are left out.
- `name` is the key to read a log with. Only a name from the list opens a file, letter for letter; anything else is a 404. So no path, `..` or link leads out of the folder.
- A folder that does not exist is an empty list (no guider on this host, or it never guided). A folder that Ara may not read is a 500 with the type `https://openastro.net/errors/guide-logs-unreadable`, on both routes, never an empty list.
- One log is the text up to what the guider had written when the client asked: the guider adds a line for every guide frame, also while the log is sent. It is packed with gzip for a client that sends `Accept-Encoding: gzip` (`Content-Encoding: gzip`), and plain for any other.
- The daemon does not read the log's content. The client does (`Phd2GuideLog`, `GuideLogStats`): one parser, also for a log that the user loads from a file.

**Reasoning:** The app keeps only the last 1200 guide points and starts again with each session, so numbers over a whole session, and anything of an earlier night, need the guider's own log. #1874 asked for `/api/v1/guider/logs`; every other guider route is under `/api/v1/equipment/guider`, so these are too.

**Compatibility:** additive. On an older daemon the list is a 404, and the app says that Ara on the rig needs an update.

**Spec ref:** `OpenAstroAra.Server/Services/GuiderLogService.cs`, `OpenAstroAra.Server/Endpoints/GuiderLogEndpoints.cs`; tests `GuiderLogServiceTest`, `GuiderLogEndpointsTest`.

**Related:** #1874, #1995.

---

## 2026-12-25 — What holds a restart when idle: all that `GET /server/busy` counts but tracking; work inside the notice queues it again (#1951)

**Endpoint(s) or area:** `POST` and `DELETE /api/v1/server/restart-on-idle`, `pending_restart` of `GET /api/v1/server/state`, and the event `server.restart_pending`. No field changes.

**Decision:**
- `status` is `queued`, and the restart waits, while anything runs that `GET /api/v1/server/busy` counts: every routine on Rig Occupancy as before, and now also one exposure or a frame that is still being saved, a guider that guides or calibrates, a dark library or a defect map that is built from the calibration screens, a slew, a package install and a storage helper. A reading that failed holds the restart too, because Ara cannot say then that the rig is idle.
- A mount that only tracks does not hold it. Tracking still counts for `GET /server/busy` only. A tracking mount whose last Slewing read failed may slew, so it holds the restart.
- Nothing ends the wait but the end of the work, or a cancel. Guiding that somebody left on, a save that never finishes (a disk that hangs), or a reading that always fails holds the restart until a person acts: `pending_restart` and `server.restart_pending` show it, `DELETE` cancels it, and `POST /api/v1/server/restart` restarts at once. A frame whose save failed waits in memory only as long as its plan, which holds the restart anyway: the end of the plan tries the save once more, then drops the frame. A mount that stops answering does not hold the restart either, once Ara marks it as lost.
- When work starts inside the 2 s notice (`server.restart_imminent`), the request is queued again: `server.restart_pending` is sent again with the first `requested_utc`, `pending_restart` is filled, `DELETE` cancels it, and a repeat POST answers `queued`. This also holds for a request that was answered with `restarting`.

**Reasoning:** the daemon restarted in the middle of a single exposure (which was lost), guiding, a slew or a package install. An update keeps the daemon away for long and must not leave a tracking mount alone; a restart takes seconds, and tracking does not end by itself, so it would hold the restart all night. A restart that waited in silence could not be seen or cancelled, but still came when the work ended.

**Compatibility:** a client that follows the events needs no change: after `server.restart_imminent` it can now get `server.restart_pending`, which means that the restart waits.

**Spec ref:** `Services/RigBusy.cs` (`HoldsRestart`), `Services/PlaceholderServerStateService.cs` (`RestartOnIdleAsync`, `RestartWhenIdleAsync`); tests `ServerRestartTest`, `RigBusyTest`.

**Related:** #1951, the 2026-12-24 "Is the rig busy" entry above

---

## 2026-12-25 — #1847 Sequence start, Take One, skip-target and the focus routines carry a declared `reason` (ADR 0022)

**Endpoint(s) or area:** the 409 of `POST /api/v1/sequences/{id}/start`, `POST /api/v1/sequences/{id}/skip-target`, `POST /api/v1/equipment/camera/exposure`, `POST /api/v1/equipment/focuser/autofocus`, `POST /api/v1/equipment/filterwheel/offsets/calibrate` and `POST /api/v1/bahtinov-focus/start`; the 409 of `POST /api/v1/equipment/guider/focus/start` while a filter offset calibration runs; the `RefusalReason` schema. No new routes.

**Decision:**
- Start answers `storage-unavailable`, `storage-full` (with `free_gb`, a number with one decimal) or `bahtinov-focus-active`. Its `mount-position-unverified` does not change.
- Take One answers `storage-unavailable`, `storage-full`, `no-camera`, `camera-busy` or `frame-catalog-unavailable` (the daemon runs without its frame catalog).
- Skip-target answers `no-target-in-hand`.
- Autofocus answers `bahtinov-focus-active`, or `offset-calibration-active` while a filter offset calibration runs.
- The start of the Bahtinov readout answers `offset-calibration-active`, `bahtinov-focus-active` (it runs already) or `another-routine-running` (a routine holds the main camera).
- Guide-camera focus answers `offset-calibration-active`. Its other 409s have no `reason` yet: ADR 0022 moves the guider endpoints later.
- The start of a filter offset calibration answers `offset-calibration-active` (one runs, or the last one still finishes), `another-routine-running` (a plan or another routine holds a camera or the focuser), `no-camera`, `focuser-not-connected`, `filter-wheel-not-connected` (the first that is missing), `offset-calibration-manual-wheel`, `offset-calibration-relative-focuser` or `offset-calibration-no-filter`.
- `another-routine-running` carries `routine`, the routine in the way: `plan`, `polar_align`, `center`, `end_night`, `guiding_step`, `position_check`, `offset_calibration`, `autofocus`, `bahtinov`, `guide_focus`, `guide_darks`, `rotation`, `live_view`, or `other` *(extended on 2026-12-26: `guiding`, and on 2026-12-27: `guide_darks_put_back`, #2321)*. An app takes a value it does not know as `other`.
- The three causes for a device that is not connected carry `missing` from this endpoint: every device that is missing, of `camera`, `focuser` and `filter_wheel`. `no-camera` from other endpoints has no `missing`.
- A missing drive and a full disk were one answer. Now `storage-unavailable` means that the drive is not there, and `storage-full` that it is there and critically full. The checks behind them do not change.
- `title` is the human title of the cause. The tokens `store_unavailable`, `bahtinov_focus_active`, `no_target_in_hand` and `offset_calibration_refused` are not sent any more. Do not match on `title`: read `reason`.
- `detail` does not change.

**Reasoning:** the app can word a refusal in the person's language only when it knows the cause. With one answer for two causes its ready sentence for a missing disk would have been wrong for a full one (the dialog in Standard Mode already said "No storage disk" for both).

**Compatibility:** an app from before this change shows `detail`, or for a missing disk at Start in Simple its own sentence. In both cases it does not offer the storage page, because it looks for the `store_unavailable` title. ADR 0022 accepts that. An app from after it, on an older rig, gets no `reason`: it still knows the `store_unavailable` title, opens the storage page and shows `detail`.

**Spec ref:** `Contracts/Refusals/RefusalCatalog.cs`, `Endpoints/SequenceEndpoints.cs`, `Endpoints/EquipmentEndpoints.cs` (`StartExposureAsync`, `RunAutofocus`, `ThrowIfCalibratingOffsets`, `StartOffsetCalibrationAsync`), `Endpoints/BahtinovFocusEndpoints.cs` (`ThrowIfMaskOn`, `StartAsync`), `Services/CameraService.cs` (`StoreRefusal`), `Services/FilterOffsetCalibrationService.cs` (`StartAsync`), `Services/BahtinovFocusService.cs` (`StartAsync`), `Services/RigOccupancy.cs` (`RunningRoutine`); client `lib/services/refusal.dart` (`nowhereToSave`). Tests `MovedRefusalAnswersTest`, `NoStorageDiskTest`, `BahtinovRunGuardTest`, `BahtinovFocusServiceTest`, `FilterOffsetCalibrationEndpointsTest`, `CompositionRootSmokeTest`, `PreferenceSyncWiringTest`.

**Related:** #1847, #1374, #1450, #1299, #1675, ADR 0022

---

## 2026-12-25 — Sky flats that the daemon starts by itself are for the next dawn only (#1185)

**Endpoint(s) or area:** the run that `sky_at_twilight` (`POST /api/v1/sequences/{id}/auto-flats-decision`, or `calibration_capture_default`) starts after a night, and three new notification conditions. No new routes or keys; `openapi.yaml` does not change.

**Decision:**
- Such a run waits for the next dawn, also when the night ended at dusk. While the sun sinks it does not move the mount, whatever the sun's altitude is.
- When the sun is up as the night ends, the daemon stores and starts no flats sequence. It posts one `warning` of category `sequence` with `related_entity_id` `flats.sky_too_late`. When no dawn comes within a day (a polar night) the id is `flats.sky_no_dawn`.
- When such a run finds the sun up later (a Resume after sunrise), it ends `completed` with `reason_code` `target_skipped` and posts the same `flats.sky_too_late`. It moves nothing, and does not pause. The rest of its plan is skipped, a park too; a camera that it cooled still warms when `warmup_at_session_end` is on.
- Such a run, and one of the panel flats that `panel_at_end` starts, never shares the rig with another run. When another run is live as the night ends, the daemon starts none. When another sequence starts, the daemon first ends the flats (`stopped`), waiting or not. Its first step runs when the last step of the flats has ended, a filter wheel, focuser or rotator that they had moved is at rest, and the mount stands still. A go-to or park of the flats that is under way does not end by itself: the daemon stops it (`slew_aborted` with `reason` `sky_flats`), turns tracking off, and confirms the stop with fresh readings of the mount. No run pauses for this stop, so a client only ends its slewing banner and asks nothing. It does not stop a move that came after the flats' own: a go-to, park, Home, unpark or pad move of a person, or a safety park. While it waits, the new run is `starting` with `current_instruction_description` "Waiting for the flats to stop". After 30 s it gives up: the new run ends `failed` with `reason_code` `rig_not_free`, no step of it has run, and `reason_text` says whether the telescope or the flats did not stop.
- For flats that give way, or that do not start because another run is live, the daemon posts one `warning` "Flats canceled: another plan is running" with `related_entity_id` `flats.sky_other_plan`, once for the same flats. The unattended hours do not raise its severity. Flats that have taken their frames and only park or warm the camera end without it.
- Such a run does not count as user activity: the unattended shutdown goes on counting down.
- The same sequence started by a person (`POST /api/v1/sequences/{id}/start`) now waits for the evening. Before, it began at once by day. Another start does not end it, and is refused (`another-plan-running`).

**Reasoning:** the mount must not move by itself hours later, when nobody expects it. A person who starts the flats asks for them at that moment.

**Compatibility:** additive. An older client shows the notification in the rig's own words (English). The app has the words of the three conditions in its own languages. An older client in Standard also opens its "Mount stopped at user request" window for the `sky_flats` stop.

**Spec ref:** `OpenAstroAra.Sequencer/Utility/NextDawnOnly.cs`, `OpenAstroAra.Server/Services/SequencerService.AutoFlats.cs`, `Services/TelescopeService.LeftMotion.cs`, `Services/LeftMoves.cs`, `Contracts/NotificationConditions.cs`; client `lib/util/notice_words.dart`, `lib/widgets/stop_mount_overlay.dart`; tests `SequencerServiceTest`, `SkyFlatsPlanTest`.

**Related:** #1185, #1846

## 2026-12-25 — One plan at a time: a start while another plan is not over is the `another-plan-running` refusal (#1185)

**Endpoint(s) or area:** the 409 of `POST /api/v1/sequences/{id}/start`; one cause more in the `RefusalReason` schema. `GET /api/v1/sequences/{id}/state` and WS `sequence.failed`: `reason_code` gains `rig_not_free`. No new routes.

**Decision:**
- While the run of another plan is not over, a start answers 409 with the `reason` `another-plan-running` (ADR 0022), and nothing starts. Starting, running, paused, waiting for the person and aborting all count: a run holds the rig until it is over (ADR 0025 rule 3).
- The parameters are `running_sequence_id`, `running_sequence_name` (null when it cannot be read) and `running_state` (as in the run state: `aborting` means that the plan was stopped already, so the answer is to wait).
- The look at the other runs and the reservation of this one are one step. Of two plans started at the same moment, one starts and the other gets the refusal.
- A start of the plan that runs is still answered 202 and starts nothing. A plan whose run is over starts again, also right after a restart of the daemon.
- Flats that the daemon starts by itself after a night, twilight or panel, do not count: their run has `gives_way` true (`GET /sequences/{id}/state`), and a plan that a person starts ends them first, waiting, paused or running. They themselves start beside no other run. See "Sky flats that the daemon starts by itself" for the notice and for what the plan waits for; both are the same for panel flats. A start of such flats while they are not over is the start of a plan that runs: 202, it starts nothing, and `gives_way` stays true. The same flats started by a person after that run is over are a plan like any other.
- This refusal comes before `mount-position-unverified`: "press Home" would move the mount under the plan that runs. Flats with `gives_way` do not hide that refusal: with an unverified mount nothing starts, and the flats go on. The gear is read again before both checks, so a plan that ends during that read does not let the next one start on an unverified mount.
- A run that was aborted or stopped and whose last step does not end is over after 5 minutes (`sequence.aborted` or `sequence.stopped` is sent, and a notification says to check the mount and the camera). It then holds nothing in Rig Occupancy, so a Home, a park and `GET /server/busy` no longer meet it. Before, that had no limit.
- `POST /api/v1/sequences/{id}/stop` still answers with a run that is `stopped` at once, while its last step may go on. A start in that time, also of the same plan, is accepted, but its first step waits until that last step has ended. Meanwhile the new run is `starting` with `current_instruction_description` "Waiting for the last step of the stopped plan to end". When the 5 minutes above are over first, the new run begins. After 30 s it gives up: the run ends `failed` with `reason_code` `rig_not_free`, no step of it has run, and `reason_text` says why. This code means that the plan did not begin: a client keeps it ready to start and does not show it as a night that is over.

**Reasoning:** both plans used the same mount, camera, filter wheel and guider. Nothing asks "stop the other one and start this one?": the person stops it first.

**Compatibility:** a client that started a second plan beside the first now gets the 409. An older app shows its `detail`, which names the plan that runs. `gives_way` is additive. An older app shows a run with `rig_not_free` as a failed one.

**Spec ref:** `Services/SequencerService.OneRun.cs`, `Services/SequencerService.AutoFlats.cs`, `Contracts/Refusals/RefusalCatalog.cs`, `Endpoints/SequenceEndpoints.cs` (`StartSequenceAsync`); client `lib/services/refusal.dart` (`anotherPlanOf`), `lib/state/sequencer/sequence_list_state.dart` (`openPlanInTheWay`). Tests `OnePlanAtATimeTest`, `SequenceStartMountGuardTest`.

**Related:** #1185, ADR 0022, ADR 0025

---

## 2026-12-26 — Switch ports carry their place among the writable ones: `writable_index` on `SwitchPortDto` (#1545)

**Endpoint(s) or area:** `GET /api/v1/equipment/switch` (and every response that carries `SwitchDto.ports`): each port gains `writable_index` (integer or null, additive).

**Decision:** `writable_index` is the place of the port among the writable ports of its switch, from `0`. It is the number that a Set Switch Value step stores as `SwitchIndex`, and the daemon takes both from the same count. A port that cannot be read now is not in `ports`, but it keeps its place, so the places can have a gap. `null` means a read-only port, or a place that is not sure because a port in front of it was never read and may be writable. A client that offers ports for a step uses this number and does not count the list. When no port has one (an older daemon, or no place that is sure), it counts only if no port id is missing in the list.

**Reasoning:** the client counted the ports that the list holds. While one port could not be read, a port that the user picked by name got the number of the port in front of it, and the step then switched another power port.

**Spec ref:** `OpenAstroAra.Server/Contracts/EquipmentDtos.cs` (`SwitchPortDto`), `SwitchService.WritablePorts`; client `SwitchPort.writableIndex`, `_SwitchPicker` in `sequence_field_editor.dart`.

**Related:** #1545; tests `SetSwitchValueStepTest`, `sequence_field_editor_test`.

## 2026-12-26 — #1847 The filter wheel, the camera connect and the cancel of the focus routines carry a declared `reason` (ADR 0022)

**Endpoint(s) or area:** the 409 of `POST /api/v1/equipment/filterwheel/change`, `/installed`, `/swap/cancel` and `/offsets/calibration/cancel`, `/save` and `/discard`; of `POST /api/v1/equipment/camera/connect`; of `POST /api/v1/autofocus/cancel`; the `RefusalReason` schema. No new routes.

**Decision:**
- A filter change and "this filter is in" (`/installed`) answer `filter-wheel-not-connected`, or `manual-wheel-no-filters` when the manual filter wheel has no named filter. From these two, `filter-wheel-not-connected` has no `missing`.
- `/installed` and `/swap/cancel` answer `not-manual-filter-wheel` when the manual filter wheel is not the selected one.
- The camera connect answers `guide-camera-in-use` when the device is the connected guider's own camera. `force=true` connects it all the same, as before.
- The cancel of a focus offset calibration answers `offset-calibration-not-running`; the save and the discard answer `offset-calibration-no-results`. They were one answer, `no_offset_calibration`.
- The cancel of an autofocus answers `autofocus-not-running`.
- `title` is the human title of the cause. The tokens `not_manual_filter_wheel`, `guide_camera_in_use`, `no_offset_calibration` and `not_running` are not sent any more. Do not match on `title`: read `reason`.
- `detail` and every status do not change. A slot that the wheel does not have is still a 400 without a `reason`.
- The other 409s of guide-camera focus have no `reason` yet: ADR 0022 moves the guider endpoints later.

**Reasoning:** the app can word a refusal in the person's language only when it knows the cause.

**Compatibility:** an app from before this change shows `detail`, as it did: no app looked for one of the four tokens. An app from after it, on an older rig, gets no `reason` and shows `detail`.

**Spec ref:** `Contracts/Refusals/RefusalCatalog.cs`, `Endpoints/EquipmentEndpoints.cs` (`ChangeFilterAsync`, `ReportFilterInstalledAsync`, `CancelManualSwapAsync`, `ConnectCameraAsync`), `Endpoints/AutofocusEndpoints.cs`, `Services/FilterWheelService.cs`, `Services/ManualFilterWheelService.cs` (`ValidatePosition`). Tests `MovedRefusalAnswersTest`, `PreferenceSyncWiringTest`, `EquipmentEndpointsFilterWheelTest`.

**Related:** #1847, #1298, #1675, the 2026-12-25 #1847 entry above, ADR 0022

---

## 2026-12-26 — One guide dark build for every page and route, with a choice of exposures and binning (#2321)

**Endpoint(s) or area:** `GET /api/v1/equipment/guider/guide-darks`, `POST /api/v1/equipment/guider/guide-darks/{build,continue,stop}`, `POST` and `DELETE /api/v1/equipment/guider/darklibrary*`, and the 409 of the routes that need the guide camera or start a plan. No new route and no new event.

**Decision:**
- **One build.** `GuideDarksService` builds every guide dark. `POST …/darklibrary/build` keeps its request, its answers and the three `guider.dark_library.*` events, and starts that same build. So its darks are on the profile's record too, and its light check stops an uncovered scope.
- What `darklibrary/build` does with less in the request: exposures that are left out are the ones Ara guides with (before: the whole list of the guider, up to 15 s), and the binning is the one in use, as before. It starts at once, because an older app has no Continue.
- `POST …/guide-darks/build` takes an optional body `{min_exposure_ms, max_exposure_ms, binnings}`. Each part is optional, and a part that is left out is what Ara guides with. A choice that this guider or camera does not have is a 400.
- The state (`GuideDarksDto`) has new fields:
  - `choices`: the exposures and binnings that can be chosen, `one_binning`, and the numbers that make up the time: the sum of the chosen exposures × `frames_per_exposure` + `per_binning_sec`, for each binning, + `light_check_sec`.
  - `progress`: the binning, exposure and frame that the build takes now. `exposure_index` and `exposure_count` count over all binnings of the build.
  - `stopping`: `soon`, or `after_frame_set` when this guider cannot stop within the exposures that it takes now.
  - `message_reason`: the token of `message`: `cover_not_closed`, `stars`, `light`, `no_copy`, `darks_not_back`, `darks_may_be_gone`, `binning_not_restored`, `no_bin_two`, `finished_anyway`, `profile_changed` or `cover_not_opened`.
  - `loaded`: the darks that the guider says it has loaded, whoever built them.
- `missing_reason` has a new value, `unrecorded`: the guider has darks that Ara did not build. The guider does not say at which gain, temperature or day they were taken, so Ara does not count them as a match. A library whose file is gone is `none`, and one that the guider reports as not `compatible` with the binning in use is `binning`, whatever the record says. `match` follows the same two rules.
- `record.sets[].chosen` is true when the person chose less than Ara may guide with. Such darks are missing only when they do not cover the binning and the exposure in use, and Ara picks by itself only from what they cover.
- `one_binning` is true when Ara cannot keep files beside the guider's own dark file (the guider runs on another computer, or as another user, as with the packages). Darks for one binning exist at a time there, and Ara guides at the binning that they are built for.
- **Events.** A build sends one `started`, its `progress`, and one `complete` or `failed`, also when it makes several calls to the guider or covers two binnings.
- **Stop** gives the guider back the binning, the exposure and the darks that it had. A guider with `cancel_dark_build` stops at once. An older one (up to 3.1.0) finishes its call, so the build gives it one exposure for each call where the darks from before can be put back, or where the record says that they match the new ones. Ara does not mix darks without a record with new ones by itself: the binning is then one call. Only a `darklibrary/build` without `clear_existing` adds to them, because it asks for that. `stop` answers after 1 s at the latest, and `stopping` tells the rest. A build that stopped or failed does not put its darks on the record.
- **Darks that cannot be put back at once** (the link to the guider dropped, which does not end the guider's own call, or the disk is full): Ara keeps its copy of them, `message_reason` is `darks_not_back`, and Ara tries again until they are back. It does this before the next build, and after a restart of Ara too. The name of the copy holds the binning that was in use before the build, so the binning comes back with it. Putting back acts on the profile that the guider has open: it waits until that is the profile of the build. It also waits while the guider guides or a routine or setup activity uses the guide camera. For the seconds that it takes, guiding and the other uses are refused as during a build (`routine` `guide_darks`). A link that drops while Ara puts things back, or a single answer that does not come, changes nothing: the copy stays until the guider has both the binning and the darks, and without a copy the binning alone waits (`binning_not_restored`). Only a guider that answers and does not take the binning is not asked again. While darks wait, `match` can refuse a switch, and Ara does not ask for a new build because of that alone, nor for the binning that the guide camera has only until the put-back.
- **Where Ara cannot keep a copy** (`one_binning`, so with the packages too) there is nothing to put back. When the guider replaced the darks, or may have after the link dropped, `message_reason` is `darks_may_be_gone`. Ara then takes the earlier darks off the record, unless the new ones do for them too (the same camera, gain, temperature and binning, and no exposure less). Only the binning of the guide camera is put back.
- **The cover** in front of an off-axis guider is opened after the build only when it was open before it.
- **`darklibrary/build` without `clear_existing`** adds to the guider's darks. When the record says that those match, it keeps what they cover: both ranges as one when no exposure between them is without a dark. Else it keeps the earlier range, unless only the new one covers the exposure in use.
- **Refusals (ADR 0022).** A build answers 409 `another-routine-running`, with `routine`, while a routine uses the guide camera, or the main camera when the guider is off-axis, while the guider guides, calibrates, is paused or has lost its star (`routine` `guiding`, a new value: an app that does not know it shows its general sentence), and while a build runs already (`routine` `guide_darks`; `darklibrary/build` keeps its problem type for that). A build also answers 409 `guide-binning-unknown`, a new reason, while the guider does not say the guide camera's binning (it gives no answer, or its camera is not connected): the build could then change the binning in use. A guider that does not have the command is taken for 1×1. A guider that is not connected is a 409 without a `reason`, as before. While a build runs, `another-routine-running` with `routine` `guide_darks` refuses the start of a plan, the start of guiding, the Guiding step, guide-camera focus and the other setup uses of the guide camera, the delete of the calibration files, and, with an off-axis guider, autofocus. A plan never waits for a build.
- `DELETE …/darklibrary` also deletes the record.

**Reasoning:** the older route wrote no record. Darks from the Calibration page were good, but the Checklist did not know them and asked for them again.

**Compatibility:** all fields are additive, and an app that does not know them shows what it showed before. An app with a server from before this change finds no `choices` and hides Change. With a server that has no `guide-darks` routes (404) it uses `darklibrary/build` as before.

**Spec ref:** `Contracts/GuideDarksDtos.cs`, `Services/GuideDarksService.cs`, `Services/GuideDarksService.Build.cs`, `Services/GuideDarksRig.cs`, `Endpoints/EquipmentEndpoints.cs`, `Endpoints/SequenceEndpoints.cs`, `OpenAstroAra.Equipment/Equipment/MyGuider/PHD2/PHD2Guider.GuideDarks.cs`; client `lib/widgets/guider/guide_darks_view.dart`.

**Related:** #2321, #2318, #2249, ADR 0016, ADR 0022, ADR 0025; the changelog fragment `changelog.d/one-guide-dark-library.md`

---

## 2026-12-26 — #1901 Bad weather closes the dome; Resume behind a dome that is not open answers `dome-not-open`

**Endpoint(s) or area:** the 409 of `POST /api/v1/sequences/{id}/resume`; the `RefusalReason` schema; `safety_policies.on_unsafe` = `pause_and_park`; the notices with the condition `unsafe`. No new route and no new field.

**Decision:**
- With `pause_and_park` and a connected dome with a shutter, the daemon closes the shutter after the mount reads parked. The first unsafe notice does not wait for it. A second notice says that the dome closed, that it stayed open because the mount is not known to be parked, or that it did not close. The last two are `critical`.
- The daemon never opens the shutter. When it is safe again and the dome does not read fully open, the run stays `paused`, the mount does not move, and a notice asks the person to open the dome and press Resume. When the dome reads fully open, `auto_resume_when_safe` works as before.
- Resume of a run that the bad weather paused answers 409 `dome-not-open` while the dome does not read fully open, and nothing moves. `dome` is what it reads: `closed`, `not_fully_open` or `not_seen` (no contact). While the conditions still read unsafe, `dome` is `still_unsafe`: nobody opens the dome yet. An app takes a value it does not know as `not_fully_open`.
- When the dome reads fully open, Resume of such a run answers 202 as before. The daemon then unparks the mount, turns tracking on, centers the target again and lets the run go on. If that fails, the run is `paused_awaiting_user` with the reason.
- A run that the weather did not pause does not change. A rig without a dome, or with a dome without a shutter, changes only in the points about the sources below. So do `park_only` and `abort_and_park`, which send none of the notices about a source: no plan waits for it.
- A weather sensor that read over its limit and then gives no reading keeps the conditions unsafe, until it reads within its limit or the person disconnects the station. A safety monitor that read unsafe and is then lost does the same, until it reads safe or the person disconnects it. A notice names what to disconnect.
- When the person takes away the last source that read unsafe (they disconnect it, or switch the weather limits off) and no other source gives a reading, `safety.safe` is sent so that the alarm ends, and a notice says that nothing watches the weather. The daemon then resumes nothing by itself, with or without a dome. The person's Resume unparks the mount and goes on. A source that comes back and reads unsafe starts a new reaction.
- A weather station that gives none of the numbers with a limit counts as no reading, not as safe.

**Reasoning:** the app promised to close the dome and the daemon did not. A roof that closes on a mount that is up breaks it, so only a mount that reads parked counts. Only a person can see that it is right to open, so the daemon does not open.

**Compatibility:** an app from before this change shows `detail`, which says the same in English.

**Spec ref:** `Services/SafetyReactionService.Dome.cs`, `Services/SafetyReactionService.Sensors.cs`, `Services/SequencerService.WeatherResume.cs`, `Contracts/Refusals/RefusalCatalog.cs` (`DomeNotOpen`); client `lib/util/friendly_error.dart`. Tests `SafetyReactionDomeTest`, `DomeInBadWeatherEndToEndTest`.

**Related:** #1901, #1689, ADR 0011, ADR 0022, ADR 0025

---

## 2026-12-26 — End Night: the warm-up ends early only when the sensor stands still

**Endpoint(s) or area:** when the step `warm_cooler` of End Night, and the warm-up of the unattended shutdown (§58.12), end sooner. No route and no field changes. This corrects the third point of the entry of 2026-12-25 (#1901).

**Decision:** besides the conditions of that entry, the sensor must stay within 0.25 °C for the same two minutes. A sensor that still gets colder, or still creeps up, starts the two minutes again.

**Reasoning:** some drivers report 0 % cooler power while the cooler still works. With the old rule a sensor that got colder counted as "no warmer", and Ara switched the cooler off too early.

**Compatibility:** none needed. The warm-up can take longer, never past its limit of 30 minutes.

**Spec ref:** `OpenAstroAra.Server/Services/ShutdownLadder.cs` (`AsWarmAsTheNight`); test `EndNightServiceTest`.

**Related:** #1901

---

## 2026-12-26 — A guide camera that dropped off: `guide_camera_lost` on the guider, and the marker `camera_reconnect_failed` (#1871)

**Endpoint(s) or area:** `GET /api/v1/equipment/guider` (`GuiderStateDto`), the `guider.event` WS event, Polar Align and guide focus. No new route.

**Decision:**
- `runtime.guide_camera_lost` (string or null) says why the guider has no guide camera, while the daemon's fault for the drop is open: `not_connected` (AlpacaBridge does not see the camera), `no_pictures` (its exposures fail), `bridge_silent` (AlpacaBridge did not answer), `keeps_dropping` (several drops in a minute), `unknown`. Null when the camera is there. `state` stays `connected`: the guider itself is there. Read a token that you do not know as "disconnected".
- `guider.event` has one more `kind`, `camera_reconnect_failed`, with the guider's text in `error`: the guider tried to reconnect the camera and could not. It is a hint to read the status, not an alarm. The drop has one `equipment.fault`, and each failed try after it changes the reason only.
- Any single picture that comes back ends the fault, also one that Polar Align or guide focus asked for.
- Polar Align and guide focus wait for a lost guide camera and go on by themselves. While they wait they keep the camera's custody (ADR 0016) and give the guider's lease back, because the guider does not look for its camera while a lease is held. The lease is asked for again before the next picture; a lease call that fails is tried again, not a reason to end. In the live loop Polar Align says `polar_align.paused`, as after failed solves, and waits without a limit: its tracking is off already.
- A Polar Align measurement plans its turns for a mount that tracks for a few minutes only. So it switches tracking off for the wait, switches it on again when the camera is back, and takes the point again. After about 8 minutes without the camera, or when the camera drops at every picture of a point, the run ends: `polar_align.error` with the new `reason` `guide_camera_lost`. No turn follows.
- A person can move the mount during that wait. So the measurement reads where the mount points when the wait starts and again when the camera is back. When the pier side is another one, an axis differs by more than 0.5°, or the mount does not say where it points, the run ends with the new `reason` `mount_moved`. No turn follows. Near the pole the hour angle is compared, not the distance on the sky. For a mount that reports J2000 within 1° of the pole, an unchanged hour angle of its own numbers, or one that turned with the sky, also counts as standing: the pole of J2000 is about 0.15° from the pole of date. The reading cannot show that the tube was turned by hand with open clutches.
- Nothing starts guiding or looping again that a person started by hand. Only a run gets its guiding back. (Changed for looping: see the next entry.)

**Reasoning:** the app showed the guider as connected and healthy without a camera, and the reason was only in the guider's log.

**Compatibility:** an older app ignores the field and the marker. A newer app on an older rig gets no field and shows the guider as before.

**Spec ref:** `Services/GuideCameraLoss.cs`, `Services/GuiderService.cs` (`OnEquipmentReconnectFailed`), `Services/GuideCameraCustody.cs` (`LendLeaseAsync`), `Services/PolarAlignService.cs` (`WaitOutGuideCameraAsync`, `WaitOutGuideCameraInMeasurementAsync`), `Services/GuideFocusService.cs`; client `lib/models/guider_status.dart` (`guideCameraLostText`), `lib/util/polar_align_error_text.dart`. Tests `GuiderLinkLostGuidingTest`, `GuideCameraLossTest`, `GuideCaptureSeamTest`, `PolarAlignServiceTest`, `guide_camera_lost_test`.

**Related:** #1871, #1191, #2169, ADR 0016

---

## 2026-12-27 — What a dropped guide camera ended: `after_camera_drop`, `live_view_waits`, and the live view starts again by itself (#1871)

**Endpoint(s) or area:** `GET /api/v1/equipment/guider` (`GuiderStateDto`), `GET /api/v1/equipment/guider/live` (`GuiderLiveDto`), `POST …/guider/live/loop` and `/live/stop`, `POST /equipment/guider/stop`, `POST …/guider/dither`. No new route.

**Decision:**
- `runtime.after_camera_drop` (string or null) says what the drop ended: `live_view_waits` (the live view is on and starts again when the camera is back) or `guiding_ended` (a person had started guiding; it stays off). Null for neither, and for a plan, which gets its guiding back.
- The live view starts again once the guider sends pictures again. It does not when a stop came meanwhile, or when guiding, a plan, Polar Align, a guide dark build or another routine has the camera. A start that the guider refuses is tried three times in about 7 seconds.
- While it waits, `live_view_waits` is true on the live view, and each stop (`/live/stop`, `/guider/stop`, Emergency Stop) ends the wait. `/guider/stop` does so also while the link to the guider is down. `/live/loop` during the wait answers at once and changes nothing.
- From the request for the live view on, by a person or by Ara after a drop, `runtime.state` is `looping` and `app_state` is `Looping`. The guider itself says `Stopped` until its first picture; `has_frame` stays false until then. When the guider ends its exposures or comes back from a restart without them, the live view is over and holds the guide camera from nobody.
- Guiding that a person started is not started again: it moves the mount, and the person can be at the telescope. `guiding_ended` stays after the camera is back, until guiding starts or a stop comes. Then the daemon also posts one notification, "Guiding is off".
- The dither route waits for a guide or dither request that the guider has still open, and then dithers. Before, the guider's refusal gave a critical "Equipment error".
- When the main camera, the mount and the guider or its camera drop together (one USB hub), the plan stays paused until the last of those that dropped is back, and guiding comes back first. When Ara gives one of them up, or the person lets it go, the plan stays paused until the person presses Resume, and a notification says so. A safety policy that ends the plan for a lost device still ends it. Every other device (focuser, filter wheel, rotator, dome, switch, flat panel) does not hold the plan, as before.
- While the Checklist's Guiding step runs, the drop belongs to the step: it ends and says that it is to be run again. `after_camera_drop` stays null, and nothing starts again by itself.

**Reasoning:** looping moves nothing, so Ara can start it again. Guiding is different.

**Compatibility:** an older app ignores the fields. A newer app on an older rig gets none, and says only why the camera is gone.

**Spec ref:** `Services/GuiderService.LiveView.cs`, `Services/FaultReactionService.SharedPause.cs`, `PHD2Guider.Dither`; client `lib/models/guider_status.dart` (`guideCameraNote`). Tests `GuiderLinkLostGuidingTest` (`AfterCameraDrop`), `GuiderFakeIntegrationTest`, `guide_camera_lost_test`.

**Related:** #1871, #2169, ADR 0016

---

## 2026-12-26 — Polar Align judges each turn by the photo after it, and notices a mount that stands still on its way Home (#2067)

**Endpoint(s) or area:** the `reason` of `polar_align.error`. No route and no field changes.

**Decision:**
- Four new reasons. `turn_not_as_told`: the photo after a turn shows less than 0.3 or more than 3 times the turn the motor was told (and 20° over at least). `turn_off_axis`: the turn was not about an axis near the pole, so the Dec axis or the camera moved. `turn_wrong_way`: on a start from here, the mount turned the other way. `home_stalled`: the mount took Find Home and stood still. After each of them the mount is stopped as at every end of a run, and the motor does not start again.
- `axis_fit_failed` stays for what only the fit can tell; it takes a turn of the same sizes as the photo after it does. A turn that used to reach the fit and fail there now ends the run one turn earlier, with its own reason.
- From Home a turn the other way is still measured: ASCOM leaves the direction of a positive rate to the driver, and from Home both ways are safe.
- The daemon remembers until it ends which way the mount turned, and turns it accordingly on the next start from here. While it does not know and a full first step the wrong way would not be safe, that start turns 5° first and takes one photo.
- On a run from here a turn that ran long is taken off the turns after it, so the sweep ends where it was checked to be safe. When too little is left to measure and one more turn would break the counterweight, horizon or clearance limit, the run ends as `not_safe_here` (an older reason) with a sentence of its own; a check that has three points finishes with them (`check_solves_total` goes from 4 to 3). An overrun of the last turn itself cannot be prevented.
- From Home, on a mount with a counterweight, no turn starts that would lift it over level by what the photos show the motor turned since Home. Such a turn is made shorter; with too little left to measure the run ends as `not_safe_here` too, with `cause` `no_turn_left_from_home`, from which the app words it. From here the event has no `cause`, and the app shows the daemon's sentence, which names the limit.
- `home_stalled` is sent only after the driver, asked at that moment, said that the mount is not at Home. A Find Home that never went out, because an earlier command had no answer, ends the run as `slew_failed` with `cause` `mount_not_answering`, not as `home_failed`.
- A Stop or an Emergency Stop while the mount is slow to answer the tracking command before Find Home no longer lets that Find Home go out.
- Between the two turns back of Measure again, and of a repeat test with an odd count, one photo is taken and judged. Measure again also takes one photo before the first of them: the bolts may have been turned since the last live photo, and that is no part of the turn.

**Reasoning:** the plan of a start from here checks one side only, and two turns ran before anything looked at the first. A Find Home that stood still was waited for for minutes. Each turn that ran long was added to a sweep whose limits were checked once, before the first turn.

**Compatibility:** additive. An older app shows the daemon's English sentence, as for every reason it does not know.

**Spec ref:** `Services/PolarAlignTurnJudge.cs`, `Services/PolarAlignService.TurnJudge.cs`, `Services/PolarAlignHomeWatch.cs`, `Services/PolarAlignService.HomeWatch.cs`; client `lib/util/polar_align_error_text.dart`; tests `PolarAlignTurnJudgeTest`, `PolarAlignHomeWatchTest`, `PolarAlignServiceTest.TurnJudge.cs`, `PolarAlignServiceTest.Overrun.cs`; playbook §45.18, §45.19.

**Related:** ADR 0022, ADR 0024, #2067.

---

## 2026-12-26 — A start of guiding is refused while the Checklist's Guiding step runs

**Endpoint(s) or area:** the 409 of `POST /api/v1/equipment/guider/start`. No new route and no new cause.

**Decision:** while the Guiding step runs, the start answers `another-routine-running` with `routine` `guiding_step` (ADR 0022). Only this step refuses it. A plan that holds the mount does not: a paused plan can get its guiding back from the guider panel. The other 409 of the route (no guider connected) has no `reason` yet.

**Reasoning:** the step moves the mount, calibrates and starts guiding itself. A start from a panel guided against its slew.

**Compatibility:** the app knew the cause and the routine already. An older app shows the same sentence when a person taps Guide.

**Spec ref:** `Services/GuiderService.cs` (`StartGuidingAsync`), `Services/RigOccupancy.cs` (`GuidingStep`); client `lib/screens/simple/simple_guide_panel.dart` (`SimpleGuideShutter`). Tests `GuiderPanelStartTest`, `CompositionRootSmokeTest`.

**Related:** #1589, #1847, ADR 0022, ADR 0025

---

## 2026-12-26 — A hand-swapped filter that is asked for again, and the guider's calibration under the Guiding step (#1185)

**Endpoint(s) or area:** `POST /api/v1/equipment/filterwheel/change` and a plan's filter change on the manual filter wheel, with the event `equipment.filter_wheel.manual_swap`; `POST /api/v1/equipment/guider/live/calibration/clear`. No new routes.

**Decision:**
- When the filter that the manual wheel already waits for is asked for again, the daemon publishes `equipment.filter_wheel.manual_swap` again, with `asked_again: true`. The key is in the payload only then. A client brings the question back, also when the user put it away with Later. Before, nothing was sent.
- A plan that asks again posts the notification again too, as nobody may be at the screen. `POST .../filterwheel/change` does not.
- `POST .../live/calibration/clear` answers 409 with the reason `another-routine-running` and the `routine` `guiding_step` while the Checklist's Guiding step runs: the step makes a calibration and guides on it. The daemon's own clear, for a mount or guide camera that changed, goes on.

**Reasoning:** a plan that waits for a filter stands still until somebody answers, so the question must not stay away.

**Compatibility:** additive. An older client reads the repeated event as the same open question and shows nothing new. It shows `detail` for the refusal, as it does for each 409 of this endpoint.

**Spec ref:** `Services/ManualFilterWheelService.cs` (`RequestSwap`), `Services/EquipmentEventPublisher.cs` (`ManualFilterSwap`), `Endpoints/EquipmentEndpoints.cs` (`ClearGuiderCalibrationAsync`); client `lib/state/rig_prompts_state.dart`, `lib/widgets/imaging/guide_camera_panel.dart`. Tests `ManualFilterWheelServiceTest`, `EquipmentEndpointsGuiderCalibrationTest`, `rig_prompts_state_test`, `guide_camera_panel_test`.

**Related:** #1185, #1298, ADR 0021, ADR 0022

---

## 2026-12-27 — A plan waits for the camera to be turned by hand: `camera_turn` on the run state (#2344)

**Endpoint(s) or area:** `GET /api/v1/sequences/{id}/state` and the events `sequence.*` that carry the run state gain `camera_turn`; `GET /api/v1/server/info` gains `camera_turns` (bool, always true); `POST /api/v1/sequences/{id}/resume` gains `keep_camera_angle`; new refusal `camera-turn-not-asked`; new notification condition `sequence.camera_turn`. No new routes. The by-hand rotation readout now also runs while a plan waits.

**Decision:**
- Without a connected rotator, Center and Rotate compares the camera's angle from its centering solve with the target's angle. When the two differ by more than the profile's rotation tolerance (a half turn counts as no turn), the run pauses as `paused_awaiting_user`, before the first light frame.
- While it waits, `camera_turn` has `target_name`, `position_angle_deg`, `camera_angle_deg`, `turn_deg` (the plan's angle minus the camera's, from -90 to +90, the readout's `delta_deg`), `tolerance_deg` and `rotator_not_connected` (the rig has a rotator that is not connected, so it can be connected instead). It is null at all other times.
- Resume stops a readout that runs, centers again and looks again. It asks again while the angle is still off.
- Resume with `keep_camera_angle: true` images this target at the angle the camera has, and the run does not ask for it again, also not after a flip. Without a `camera_turn` it answers 409 `camera-turn-not-asked` and changes nothing.
- The panels of a mosaic ask once. Center Only does not ask. A Center and Rotate that takes its angle from its target, where the angle is 0° (NINA's value when nobody set one), does not ask either.
- `CenterAndRotate` steps gain an optional `AngleChosen`. Simple Mode writes `false` on a target that was framed with the angle left at 0°: the step goes to the framing centre, a rotator still turns to 0°, and nobody is asked. Any other angle asks, whatever `AngleChosen` says. Absent means chosen on a step with its own coordinates, and not chosen on one that goes to the target of its Deep Sky Object block; `true` means chosen on both (#2501). A mosaic never has it, because its panels only fit together at the angle they were drawn at.
- `camera_turns` in `/server/info` says that the plans of this daemon wait for the camera. The app says before the start that a plan will pause only when the field is true.
- An off-axis guider turns with the camera. When the camera stands more than 1° from where the run asked (a half turn is a pier flip and counts as no turn), or when nobody looked at it since, tonight's guider calibration is not reused: the next guiding start calibrates again (a calibration made while the run still waits does not answer the question), and `ready_tonight` in the guider tuning state is false until then. A separate guide scope keeps its calibration.
- When the run asks, the by-hand readout forgets what it measured before, so `GET /api/v1/rotation-assist/state` has no result of an earlier target or night.

**Reasoning:** before, the run centered and imaged at whatever angle the camera had, and said nothing.

**Compatibility:** additive. An older client sees a normal pause with its reason in words, and its Resume works. A newer client with an older daemon reads no `camera_turn` and no `camera_turns`, and shows nothing. A plan that ran through before with the camera at another angle now pauses.

**Spec ref:** `OpenAstroAra.Sequencer/Utility/CameraTurns.cs`, `SequenceItem/Platesolving/CenterAndRotate.cs`, `Services/SequencerService.CameraTurn.cs`, `Services/GuiderService.TonightCalibration.cs`, `Contracts/SequenceDtos.cs`, `Contracts/ServerStateDtos.cs`; client `lib/state/turns_by_hand_state.dart`, `lib/state/rig_prompts_state.dart`, `lib/widgets/camera_turn_page.dart`. Tests `CameraTurnTest`, `SequencerCameraTurnTest`, `GuiderFakeIntegrationTest`, `camera_turn_test`, `turns_by_hand_state_test`.

**Related:** #2344, ADR 0021, ADR 0022

---

## 2026-12-26 — `/server/info` says if plans run the loops on the safety monitor (#1185)

**Endpoint(s) or area:** `GET /api/v1/server/info` (`ServerInfoDto`) gains `safety_loops` (bool, always true).

**Decision:** the daemon says that its plans run `SafetyMonitorCondition` (Loop While Safe) and `LoopWhileUnsafe`. An older daemon loads them as unknown conditions and leaves out their whole block. The app reads the field when an imported NINA plan has one of the two, and warns before the upload if the field is missing, the rig does not answer, or none is connected.

**Reasoning:** the version number does not tell the two daemons apart, and the older one says nothing itself.

**Compatibility:** additive. A client reads a missing field as false. An older client ignores it; it warns of the two loops with every rig.

**Spec ref:** `Contracts/ServerStateDtos.cs`; client `lib/services/server_api.dart`, `lib/widgets/sequencer/sequence_import.dart`; `docs/specs/sequence-v2.md`. Tests `CompositionRootSmokeTest`, `server_api_info_test`, `sequence_import_test`.

**Related:** #1185, ADR 0018

---

## 2026-12-27 — Guide darks: a build that the guider still runs, a camera that did not come back, and a guide exposure that the guider does not have (#2321)

**Endpoint(s) or area:** `GET` and `POST /api/v1/equipment/guider/guide-darks*`, `GET /api/v1/equipment/guider/darklibrary*` and the other answers with `CalibrationFilesStatusDto`, `GET /api/v1/equipment/guider/advanced`, `POST /api/v1/equipment/guider/profile/push`, the connect of the guider, and the 409 of each start that a guide dark build refuses, `POST /api/v1/sequences/{id}/start` among them. No new route, field or event.

**Decision:**
- `message_reason` of the guide darks has a new value, `earlier_build`: the guider still takes the darks of a build that Ara no longer knows (Ara started again, or the link dropped). Ara ends such a build itself when the guider has `cancel_dark_build`, and the new one goes on. Only an older guider gives this answer.
- `darks_not_back` and `binning_not_restored` now also cover a guide camera that did not connect again after the change of binning. This is not a refusal of the binning: Ara tries again once a minute while the camera is away, and at once when the guider says its binning. Only a guider that refuses the change of binning itself is not asked again. The first try that fails posts the notifications of a failed connect; the tries after it post none.
- `dark_min_exposure_seconds_loaded` and `dark_max_exposure_seconds_loaded` are always in seconds. A guider before 3.0.0, and PHD2, put milliseconds in them. The daemon goes by the version of the guider.
- The guider takes only the exposures on its own list. When a push sends a `guide_exposure_ms` that is not on it, the daemon sets the closest one (the longer of two that are as close), writes that value into the profile (`profile.updated`, as with each change that the rig makes itself), posts a notification of severity `warning` and lists it in `not_applied` of that push. `PUT /api/v1/profile/phd2` accepts the value as before, because the list is known only while a guider is connected. The notification has `related_entity_type` `condition`, `related_entity_id` `guider.exposure_replaced` and `payload` `{ asked_ms, used_ms }`, so that an app can say it in its own language; the unattended hours do not raise its severity. An exposure on the list that the guider refuses for another reason stays in the profile and is in `not_applied`, as before.
- `another-routine-running` has a new `routine`, `guide_darks_put_back`: no build runs, and Ara puts back what an earlier one changed (the binning, the darks). It refuses what `guide_darks` refuses during a build, and a new build and the defect map build as well. Nothing can be stopped; it is over in seconds, or after about 15 s when the guide camera does not connect.

**Reasoning:** the guider kept its old exposure, and only a log line said so. While the guide camera is away, Ara tries to put its binning back once a minute: a start that fell into such a try was told to stop a build that did not run.

**Compatibility:** an app that does not know `earlier_build` shows `message`. An app that knows `profile.updated` reads the new exposure by itself. An app that does not know `guider.exposure_replaced` shows the English `title` and `message`. An app that does not know `guide_darks_put_back` takes it as `other`, with its general sentence. The Calibration section of Standard in an older app reads no `reason`: there a refused defect map build, or a refused delete of the calibration files, shows only that the last guider request failed.

**Spec ref:** `Services/GuideDarksService.Build.cs` (`EndEarlierBuildAsync`, `PutBackAsync`), `Services/GuiderService.GuideDarks.cs` (`LoadedExposureSeconds`), `Services/GuiderService.ProfilePush.cs` (`OnGuideExposureReplaced`), `OpenAstroAra.Equipment/Equipment/MyGuider/PHD2/PHD2Guider.GuiderEngineConfig.cs` (`SetNearestExposureAsync`); `Contracts/NotificationConditions.cs`; client `lib/state/guider/guide_darks_state.dart`, `lib/widgets/guider/guide_darks_view.dart`, `lib/widgets/equipment/guider_calibration_dialog.dart`, `lib/util/notice_words.dart`. Tests `GuideDarksBuildTest`, `GuideDarksOnGuiderTest`, `GuideExposureOfferedTest`, `notice_words_test`.

**Related:** #2321, the 2026-12-26 entry on the one guide dark build, ADR 0016

---

## 2026-12-27 — A failed calibration does not go back to one that no longer fits (#2360)

**Endpoint(s) or area:** a plan's Start Guiding and the guider step of a meridian flip; the text of a paused run and of the notifications "Guiding did not come back after the flip" and "Guiding did not start again"; the diagnostic `guider.calibration.failed`. No new route, field or event; `openapi.yaml` does not change.

**Decision:** amends the 2026-11-10 entry on the calibration of each night and the 2026-12-02 entry on the start after a flip.
- The daemon knows that tonight's calibration is wrong when the guide camera, the guide optics or the guider's mount changed, when an off-axis guider turned with its rotator, or when it turned with a camera that a person turned. When a new calibration fails then, `restore_calibration` is not called and nothing guides on the earlier one. The start fails and the run pauses as `paused_awaiting_user`.
- Start Guiding asks the guider a second time before it pauses, as before. After a flip a plan with `RecalibrateGuider` asks for a new calibration two times. A calibration that ran and failed is not asked for again.
- After such a failed start the daemon sends the guider `clear_calibration`. A guider that found no star had not erased the earlier calibration, and would guide on it later. Guiding that runs keeps its calibration.
- `guider.calibration.failed` says that the guider guides on its earlier calibration, so it is cleared then too.
- The reason in the texts gets a second half: `the guider found no guide star; the old calibration no longer fits, because the rotator turned`.
- With no calibration of tonight, and after a flip while tonight's still fits, the way back to the earlier calibration stays.

**Reasoning:** after a rotator turn the corrections go the wrong way by the angle of the turn. A paused run loses less than a night of frames guided like that.

**Compatibility:** an older client shows the longer reason as it shows any other.

**Spec ref:** `Services/GuiderService.Sequencer.cs` (`TryRecalibrateAndGuideAsync`, `TryStartCalibratedTonightAsync`), `Services/GuiderService.TonightCalibration.cs` (`WhyCalibrationNoLongerFits`, `DropCalibrationThatNoLongerFitsAsync`), `Services/MeridianFlipExecutor.cs`, `OpenAstroAra.Sequencer/SequenceItem/Guider/StartGuiding.cs` (`PlainReason`).

**Related:** #2360, #1716, #1589, #2344; tests `GuiderFakeIntegrationTest`, `GuiderCalibrationFailureTest`, `StartGuidingPauseTest`, `MeridianFlipExecutorTest`, `MeridianFlipGuiderEndToEndTest`.

---

## 2026-12-27 — The camera's angle is kept with the guider's calibration: `camera_angle` (#2361)

**Endpoint(s) or area:** `GET /api/v1/profile/calibration-state` (`CalibrationStateDto`) gains `camera_angle`, and `GuidingTuneRecordDto` (`guider_calibration` there, `calibrated_tonight` in the Guiding step's status) gains `camera_angle` too. Both are a new `CameraAngleDto` or null: `position_angle_deg` (from north through east), `dec_deg` and `mirrored` of the picture that was solved. No new route, reason or event.

**Decision:** an off-axis guider turns with the camera, so a calibration is wrong after a turn, whoever made it. This widens the rule of the #2344 entry, which knew only a turn that a run had asked for.
- The daemon looks at the angle in every centering that worked (a plan's, the user's, the flip's) and in every solved picture of the Rotate camera readout. The last look is `calibration_state.camera_angle`. A calibration that completes copies it into its own `camera_angle`.
- More than 1° between the two means that the calibration is not used again, as after a turn that a run asked for. It also holds for a calibration of an earlier night, and after a restart of the daemon. The calibration then loses its `camera_angle` (null), so a camera that was turned back does not make it fit again: the angle it had was that of the last look before it, which can be from another night, with the camera remounted since.
- Half a turn is a meridian flip and counts as no turn. The limit is 1°/cos(dec), with the higher declination of the two looks: near the pole a telescope that is not square to its mount turns the solved angle by itself, and differently on each side of the pier. A look above 80° that agrees with an earlier one below 80° does not replace it. When the calibration's own look was above 80°, a later look is also compared with the last one below 80°. A look above about 89.4° counts as none, because every angle would be within the limit there.
- A turn does not mirror a picture. One look that is mirrored against the last one is a wrong solve and is ignored. A second one that agrees with it is another camera or light path, and the guider calibrates again.
- When no angle was known as the guider calibrated, the first look afterwards makes it calibrate again. The daemon cannot know whether somebody turned the camera in between. That happens once, because the angle is kept from then on, over nights and restarts. Without any look (no plate solver, no solve that worked) nothing changes.
- Another main camera, or one that was off for a focal reducer, is judged by its angle: at the old angle the calibration stays, at another one the guider calibrates again. The picture's scale plays no part.
- With a rotator that is connected now and was connected as the guider calibrated, only the rotator's own angle counts, as before. A separate guide scope is not looked at, and its profile gets no `camera_angle`.
- A calibration that the daemon only saw complete (a guider without one calibrates at a plain start) is now kept in the profile too, once the guider guides.
- A start that needs a new calibration stops a guider that already guides. Before, it answered "guiding" with nothing calibrated, and the daemon noted the old calibration as made now, at the new angle. A calibration that completed while the start waited for its turn counts as the new one.
- A plan's step or a flip that asks for a new calibration leaves a guider alone that guides on a calibration of tonight that fits, as NINA does. So a run that was paused while the guider calibrated does not calibrate twice, also while the mount's driver names the wrong pier side and the calibration was made under that side. **Calibrate again** always calibrates.

**Reasoning:** the user guide asked the person to remember **Calibrate again**. An extra calibration takes some minutes; a missed turn sends the corrections the wrong way and costs frames.

**Compatibility:** additive. No client reads the field. A profile without it loads with null. An older daemon drops it when it writes the profile; the next look after an update then counts as the first one.

**Spec ref:** `Services/GuiderService.TonightCalibration.cs` (`CameraAngleSeen`, `Turned`, `CameraTurnedSinceCalibration`), `Services/CameraAngleFeed.cs`, `Services/CenteringService.cs`, `Services/RotationAssistService.cs`, `Contracts/ProfileDtos.cs`, `OpenAstroAra.Equipment/Equipment/MyGuider/PHD2/PHD2Guider.cs` (`StartGuidingCore`).

**Related:** #2361, #2344, #2360; tests `CameraTurnedSinceCalibrationTest`, `GuiderFakeIntegrationTest`, `GuiderCalibrationFailureTest`, `CenteringBlurredStarsTest`, `RotationAssistServiceTest`.

---

## 2026-12-27 — The collimation verdict says which picture it was read from: `focuser_position` (#1134)

**Endpoint(s) or area:** the event `autofocus.collimation_verdict`. No new routes.

**Decision:** the payload gains `focuser_position` (int), the focuser position of the one probe that was measured. `direction_degrees` belongs to that picture. The daemon reads the probes above best focus first, from the furthest inward, and those below only after them. It publishes nothing when the profile's telescope type is `refractor`. When the seeing hides the shift of the shadow but one side of the rings is clearly brighter (coma of a tilted mirror), `offset_percent` and `direction_degrees` come from that brighter side; the size is then a cautious one. It publishes no `good` when any probe of the sweep shows rings that are brighter on one side.

**Reasoning:** a shadow that sits off the axis changes sides when the focuser crosses focus, so a direction without its picture says nothing.

**Compatibility:** additive. An older client ignores the field. A client that finds none leaves the sentence out.

**Spec ref:** `Services/AutofocusSweepService.cs` (`EvaluateCollimationQuietlyAsync`), `Contracts/WsEvents/WsEventCatalog.cs`; client `lib/models/collimation_verdict.dart`, `lib/widgets/focus/collimation_dial.dart`. Tests `CollimationPicturesTest`, `collimation_verdict_test`, `focusing_pane_test`, `simple_focus_panel_test`.

**Related:** #1134, #1139

---

## 2026-12-27 — Polar Align does not move a mount that connected less than 35 s ago (#2067)

**Endpoint(s) or area:** `GET /api/v1/equipment/polaralign/status` (`PolarAlignStateDto`) and `polar_align.stage` gain `waiting_for_mount` (bool). `polar_align.error` `mount_moved` gets two more occasions, and its sentence no longer speaks of a wait. `slew_failed` gets one more `cause`, `mount_reconnecting`. `stop_unconfirmed` (2026-11-20 entry) gets one exception. No new routes, reasons or events; `openapi.yaml` does not change.

**Decision:** a driver may answer with the position it read as it connected to the mount for a while, with a new time on each answer (the iOptron driver of AlpacaBridge 5 and 6: for 30 s). A lost stop cannot be seen in that time. So Polar Align starts no RA motor and no Find Home while the mount's connection is under 35 s old, for every mount and driver.

- The connection's age counts from when the daemon last connected to the mount: the person's Connect, a reconnect after a lost link, a change of AlpacaBridge or of the mount. The driver connected to the mount before it answered that, so the age is never too high.
- The wait comes before the first frame of a run, and before every turn and Find Home, so also after a reconnect in the middle of a run. A run on a connection that is old enough does not wait. A link that comes back while a turn runs ends the run, as before.
- `waiting_for_mount` is true while it waits; a `polar_align.stage` event goes out as the wait begins and as it ends. `state` and `stage` stay what they were. `stop`, and a stop from outside, end the wait at once.
- A mount that connects again and again is waited for 2 minutes for one move. Then the run ends as `slew_failed` with the new `cause` `mount_reconnecting`, and nothing moves.
- The start read Home, or the place the turns were planned from, from the same driver, so somebody may have moved the mount since. After the wait before the first frame the daemon looks again: a mount that is no longer at Home (and did not track), or points more than 0.5° from where the start saw it, ends the run as `mount_moved` with nothing turned.
- The daemon's status, which a start goes by, can show the old position some seconds longer than the driver does. So the first frame of every start from Home, on a mount that can find Home, comes after the driver itself was asked whether the mount is there, however old the connection is. A driver that gives no answer is asked for the position instead.
- A turn that had to wait looks again too: a mount that does not point where it did as the wait began ends the run as `mount_moved`. A Find Home does not need that.
- When the driver gives no position after a wait, the daemon asks again for up to 25 s; when none comes, the run ends as `mount_moved` too. A position without the pier side is asked for three times, and then compared without the side. The same holds after the wait for a lost guide camera (2026-12-26 entry).
- A mount that connected again while the run was open leaves its position `stop_unconfirmed`, as before. The exception: the run's own Find Home then brought the mount Home on that connection, and the driver, asked right before it, had said that the mount was not at Home. That is what an ordinary Find Home clears the same reason on. Another reconnect after that counts again.
- When the connection was lost in the middle of a move and is under 35 s old, the run's exit cannot wait. It sends the mount all three rounds of stops before it calls the mount still.

What the daemon cannot see: another program that disconnects the mount in the bridge and connects it again while the daemon's own connection stands. AlpacaBridge 5 and 6 do not connect an iOptron mount again by themselves.

**Reasoning:** no reading in those 30 s tells a mount that stands still from one whose stop was lost. The position that does not change over a turn would give it away, but only after the motor has run on for up to 30 s. A wait before the motor starts avoids the case. It holds for every driver because ADR 0003 rule 2 forbids a branch on a driver's name.

**Compatibility:** an older client ignores the new field and shows its usual line for the step. A newer client shows no wait from an older daemon.

**Spec ref:** `Services/PolarAlignService.MountWait.cs`, `Services/PolarAlignService.Chain.cs` (`GoHomeAsync`), `Services/PolarAlignService.StopCheck.cs` (`WatchUntilStillAsync`), `Services/IMountMotionControl.cs` (`ConnectedFor`), `Services/TelescopeService.cs`; client `lib/widgets/imaging/polar_flow.dart` (`polarFlowLine`).

**Related:** #2067, ADR 0024 rule 5, ADR 0003 rule 2, the 2026-12-15 entry on the stop of a turn; tests `PolarAlignServiceTest` (`PolarAlignServiceTest.MountWait.cs`), `TelescopeOwedStopTest.ConnectedFor_counts_from_the_newest_connect_and_is_null_without_a_mount`, client `test/both_looks/polar_waits_for_mount_test.dart`.

---

## 2026-12-27 — A run paused for a lost device stays paused when the sky was unsafe during the pause (#2368)

**Endpoint(s) or area:** the reaction to a lost device or guider (`equipment.fault_action`, notifications) and the safety reaction. No new route, field or event; `openapi.yaml` does not change.

**Decision:**
- A run that the daemon paused for a lost device goes on by itself only when the sky was safe for the whole pause. "Unsafe" is what the safety reaction acts on: the monitor, a weather limit, or a source that is lost after an unsafe reading. With `on_unsafe: ignore` nothing changes.
- Else the run stays `paused` until a person's Resume, also when it is safe again. The device's `recovered` or `readopted` action then has `resumed_runs: 0`, and the notification says that the device is back and that the run waits because of the sky. The daemon does not unpark, slew or guide for it.
- When it is safe again, the notification "Safe again — the plan stays paused" says that the run still waits.
- A run that the safety reaction paused, or took over from a lost guide star, stays with that reaction. It unparks, re-centers and resumes it as before.
- A person's Resume does what it did before. It does not unpark the mount for a run that only a lost device paused.
- The notification for a guider that is back is "Guider back" when guiding was off. Before, it was "Guiding restored".

**Reasoning:** the safety reaction parks the mount also for a run that is paused already, but it brings back only the runs it paused itself. The run of the lost device went on under an unsafe sky, on a parked mount.

**Compatibility:** no change of shape. A client that waits for the run to go on after that action reads `resumed_runs`, as it does when another device is still lost.

**Spec ref:** `Services/SequencerService.SkyHold.cs`, `Services/SequencerService.cs` (`ResumeRunsAsync`), `Services/SafetyReactionService.OtherPauses.cs`, `Services/FaultReactionService.cs`, `Services/FaultReactionService.SharedPause.cs`.

**Related:** #2368, #2369, #1901; tests `DomeInBadWeatherEndToEndTest` (`DomeInBadWeatherEndToEndTest.LostDevice.cs`), `FaultReactionServiceTest`.

---

## 2026-12-27 — Stop Mount pauses the plan before the mount has answered, and Ara waits for the person (#2067)

**Endpoint(s) or area:** `POST /api/v1/equipment/telescope/abort`, `POST /api/v1/sequences/{id}/resume`, the unattended shutdown and the automatic resumes. No new route, field or event; `openapi.yaml` does not change.

**Decision:**
- `abort` counts the stop, sends it and pauses the active runs at once. The answer still waits for the mount, and still says when the stop failed. Before, the runs were paused after the mount had answered. A GoTo of a plan that begins between the count and the pause is dropped.
- After a person's stop no trigger of the plan starts before Resume, also not a meridian flip, which runs through an ordinary pause. The triggers are asked again after Resume.
- `abort` also ends a start of guiding that runs, whoever asked for it, and stops a guider that calibrates: its pulses move the mount. The answer does not wait for that. Guiding that runs goes on. `pause` does none of this. When the stop ends a start of guiding that the daemon made after a lost guider link or guide camera, guiding stays off, Resume does not start it, and the notification "Guiding is off" says so.
- A stop while Resume brings the mount back, re-centers or refocuses ends that. An autofocus ends as after a cancel: with the usual setting the focuser goes back first. After a person's stop the run waits, with no unattended shutdown: as `paused`, or as `paused_awaiting_user` when Resume still brought the mount back. A new Resume starts again with the re-center, unless its body says `recenter: false`. A Resume that comes while the earlier re-center or autofocus still ends counts the same, and its own body says what is done. After a stop that a reaction of the daemon sent, the run is held for the person as before (`paused_awaiting_user`), and the unattended shutdown counts.
- After a person's stop nothing counts down to a park: a countdown that runs ends, and a stop in the GoTo back to the target after a failed flip, or while guiding comes back after Resume, starts none. Guiding that is started on the panel afterwards starts none either.
- A GoTo of a plan that ends because the daemon itself parked or stopped the mount holds the run as `paused_awaiting_user`, and the unattended shutdown counts. When the daemon parks or stops the mount after a flip and its re-center are done, the flip counts as done: a pause of the weather reaction stays `paused` and ends by itself, and a run that nobody paused becomes `paused_awaiting_user` with the notification "The plan waits after the meridian flip".
- The automatic resume after bad weather and the recovery of a lost guide star, guider link or guide camera do not take a run on after a person's stop. They do not unpark, slew, park or guide it. The automatic resume posts the notification "Safe again — the plan stays paused".
- A person's stop is one with the reason `user_request`, `emergency_stop`, `pad_stop` or `findhome`, or with reasons the daemon does not know.

**Reasoning:** on a slow mount the answer to the stop takes a second. In that time Resume sent its next GoTo by itself, and the run read `paused` while the mount slewed.

**Compatibility:** no change for a client. It can see `sequence.paused` before the answer to `abort`.

**Spec ref:** `Services/MountStopHandler.cs`, `Services/MountStopWatch.cs`, `Services/SequencerService.cs` (`HoldRunsAfterMountStopAsync`), `Services/SequencerService.ResumeRefinement.cs`, `Services/TargetRecenter.cs`, `Services/SafetyReactionService.cs`, `Services/GuiderService.StarLostRecovery.cs`, `Services/GuiderService.GuidingRestore.cs`, `Services/MeridianFlipExecutor.cs`, `Utility/PauseGate.cs`.

**Related:** #2067, #2107; tests `StopMountAndTheRunTest`, `MountStopHandlerTest`, `TargetRecenterTest`, `DomeInBadWeatherEndToEndTest`, `GuiderStarLostWatchTest`.

---

## 2026-12-27 — A person's GoTo is put in the frame the mount reports (#2367)

**Endpoint(s) or area:** `POST /api/v1/equipment/telescope/slew`, `runtime` of `GET /api/v1/equipment/telescope`, the event `telescope.slew_started`.

**Decision:**
- The body takes an optional `epoch`: `J2000` or `JNOW`, the frame of its two coordinates. Any other value is a 400, and nothing is sent.
- A GoTo without `epoch` is in JNOW. The daemon puts every GoTo in the frame the mount reports, with the code a plan's GoTo uses. Before, the numbers went to the mount unchanged, so a mount that reports J2000 stopped about a third of a degree off the target.
- A sync (`sync: true`) without `epoch` is in the mount's own frame already and goes to it unchanged, as before. The app converts its solve before it syncs. A sync that names its `epoch` is converted like a GoTo.
- While the mount's frame cannot be read, a GoTo, and a sync that names its `epoch`, is refused with 409 and the `reason` `mount-frame-unknown`. The daemon reads the frame itself before it refuses, for up to 10 s, and never guesses. The guider is not stopped and tracking is not turned on.
- The GoTo counts as asked from the request, not from its send. An `abort` that comes while the frame is read drops it.
- `runtime.mount_epoch` says the frame the mount reports, `J2000` or `JNOW`. The position, the target and the targets of `telescope.slew_started` are in that frame. It is null until the frame was read.

**Reasoning:** the planetarium gives JNOW, and only the daemon knows what the mount counts in. One place that converts keeps the app, the Guiding step and a script the same.

**Compatibility:** an older app sends no `epoch` and gets the right place. On a mount that reports J2000 its "Go to" card can stay open for up to 3 minutes after a short slew: it compares the position with the JNOW numbers. A newer app with an older daemon reads no `mount_epoch` and compares in JNOW, which that daemon sent. A script that sent J2000 numbers to a mount that reports J2000 must now add `"epoch": "J2000"`.

**Spec ref:** `Services/TelescopeService.cs` (`SlewAdmittedAsync`, `InMountFrameAsync`), `Services/TelescopeService.Mediator.cs` (`ResolveEquatorialSystemAsync`, `MapSlewEpoch`, `TransformBestEffort`), `Contracts/EquipmentDtos.cs`, `Contracts/Refusals/RefusalCatalog.cs`.

**Related:** #2367, #1124, ADR 0022, ADR 0026; tests `TelescopePersonGotoFrameTest`, client `test/state/sky_atlas/sky_goto_state_test.dart`, `tool/page_logic/mount_moves.test.js`.

---

## 2026-12-29 — A rotator that is not connected is a 409 `rotator-not-connected`, not a 500 (#2366)

**Endpoint(s) or area:** `POST /api/v1/equipment/rotator/move`, `/reverse`, `/sync` and `/halt`; the `RefusalReason` schema. No new routes.

**Decision:**
- With no rotator connected each of the four answers 409 with the `reason` `rotator-not-connected`. Nothing is sent. Before, the answer was a 500.
- An angle that is not in [0, 360) on `/move` or `/sync` is a 400 without a `reason`. Before, it was a 500. The angle is checked first, so it is a 400 with no rotator connected too.
- A daemon that shuts down still answers 5xx, and so does a halt that the driver does not take.
- The rotator is the first device class of #2366. The flat panel, the dome, the focuser and the camera's exposure abort follow, one per change.

**Reasoning:** a 500 told the person to look in the logs, and all they had to do was to connect the rotator.

**Compatibility:** an app from before this change shows `detail`. An app from after it, on an older rig, still gets the 500.

**Spec ref:** `Contracts/Refusals/RefusalCatalog.cs`, `Endpoints/EquipmentEndpoints.cs` (`CommandWithValueAsync`, which the filter change uses too), `Services/RotatorService.cs`; client `lib/services/refusal.dart`, `lib/util/friendly_error.dart`.

**Related:** #2366, #1847, ADR 0022; tests `DeviceCommandAnswersTest`, `RefusalHandlerTest`, client `simple_rotator_window_test`, `equipment_rotator_panel_test`.

---

## 2026-12-29 — A flat panel that is not connected is a 409 `flat-panel-not-connected`, not a 500 (#2366)

**Endpoint(s) or area:** `POST /api/v1/equipment/flatdevice/apply`; the `RefusalReason` schema. No new routes.

**Decision:**
- With no flat panel connected the answer is a 409 with the `reason` `flat-panel-not-connected`. Nothing is sent. Before, the answer was a 500.
- A `brightness` below 0, or above the panel's maximum when Ara knows it, is a 400 without a `reason`. Before, it was a 500. The brightness is checked first, so a value below 0 is a 400 with no flat panel connected too.
- A daemon that shuts down still answers 5xx.
- The flat panel is the second device class of #2366, after the rotator.

**Reasoning:** the same as for the rotator: the person only has to connect the flat panel.

**Compatibility:** an app from before this change shows `detail`. An app from after it, on an older rig, still gets the 500.

**Spec ref:** `Contracts/Refusals/RefusalCatalog.cs`, `Endpoints/EquipmentEndpoints.cs` (`CommandWithValueAsync`), `Services/FlatDeviceService.cs`; client `lib/services/refusal.dart`, `lib/util/friendly_error.dart`.

**Related:** #2366, #1847, ADR 0022; tests `DeviceCommandAnswersTest`, `RefusalHandlerTest`, client `simple_flat_panel_window_test`, `equipment_flat_panel_test`.

---

## 2026-12-29 — A dome that is not connected is a 409 `dome-not-connected`, not a 500 (#2366)

**Endpoint(s) or area:** `POST /api/v1/equipment/dome/slew`, `/sync`, `/follow`, `/park`, `/findhome`, `/abort`, `/setpark`, `/shutter/open` and `/shutter/close`; the `RefusalReason` schema. No new routes.

**Decision:**
- With no dome connected each command answers 409 with the `reason` `dome-not-connected`. Nothing is sent. Before, the answer was a 500.
- `/follow` with `enabled: true` answered a 409 without a `reason` for this. It now has the same `reason`. Its other 409 answers (the dome cannot turn to an azimuth or has not said yet, the geometry is not set) stay as they are, with the cause in `detail`. `enabled: false` is still a 200.
- An azimuth that is not in [0, 360) on `/slew` or `/sync` is a 400 without a `reason`. Before, it was a 500. The azimuth is checked first, so it is a 400 with no dome connected too.
- A daemon that shuts down still answers 5xx. `/follow` reads only the last status, so it never did.
- The dome is the third device class of #2366, after the rotator and the flat panel.

**Reasoning:** the same as for the rotator: the person only has to connect the dome.

**Compatibility:** an app from before this change shows `detail`. An app from after it, on an older rig, still gets the 500.

**Spec ref:** `Contracts/Refusals/RefusalCatalog.cs`, `Endpoints/EquipmentEndpoints.cs` (`CommandWithValueAsync`, `StateConflictAs409Async`), `Services/DomeService.cs`, `Services/DomeFollower.cs`; client `lib/services/refusal.dart`, `lib/util/friendly_error.dart`.

**Related:** #2366, #1847, ADR 0022; tests `DeviceCommandAnswersTest`, `RefusalHandlerTest`, client `simple_dome_window_test`, `equipment_dome_panel_test`.

---

## 2026-12-29 — A focuser that is not connected is a 409 `focuser-not-connected` (#2366)

**Endpoint(s) or area:** `POST /api/v1/equipment/focuser/move`, `/halt`, `/setzero`, `/calibrate` and `/calibrate/abort`. No new routes and no new `reason`.

**Decision:**
- With no focuser connected each of the five answers 409 with the `reason` `focuser-not-connected`, which the focus offset calibration has too. There is no `missing` here. Nothing is sent. Before, `/move` and `/halt` answered a 500, and the other three a 409 without a `reason`. This replaces the 500 that the entry of 2026-11-10 gave for the halt.
- The other 409 answers of `/setzero`, `/calibrate` and `/calibrate/abort` stay as they are, with the cause in `detail`.
- A `target_position` past the travel of the focuser on `/move` is a 400 without a `reason`. Before, it was a 500. Ara reads the travel from the focuser, so with no focuser connected the answer is the 409.
- A daemon that shuts down still answers 5xx, and so does a halt that the driver does not take.
- The focuser is the fourth device class of #2366, after the rotator, the flat panel and the dome.

**Reasoning:** the same as for the rotator: the person only has to connect the focuser.

**Compatibility:** an app from before this change knows the `reason` already and shows its own words for it. An app from after it, on an older rig, still gets the 500.

**Spec ref:** `Endpoints/EquipmentEndpoints.cs` (`CommandWithValueAsync`, `StateConflictAs409Async`), `Services/FocuserService.cs`; client `lib/util/friendly_error.dart`.

**Related:** #2366, #1847, #1542, #1856, ADR 0022; tests `DeviceCommandAnswersTest`, `FocuserServiceTest`, client `simple_focuser_window_test`, `equipment_focuser_panel_test`.

---

## 2026-12-29 — Camera commands with no camera connected are a 409 `no-camera` (#2366)

**Endpoint(s) or area:** `POST /api/v1/equipment/camera/exposure/abort`, `/cooler`, `/readoutmode` and `/liveview/start`. No new routes and no new `reason`.

**Decision:**
- With no camera connected `/exposure/abort` answers 409 with the `reason` `no-camera`, which `/exposure` has already. Nothing is sent. Before, the answer was a 500.
- `/cooler`, `/readoutmode` and `/liveview/start` ask the same check of the camera. They answered a 409 without a `reason` for this, and now have the same `reason`. Their other 409 and 400 answers stay as they are.
- `/exposure/abort` still answers 5xx when the daemon shuts down or the driver does not take the stop. `/cooler` answers 5xx when the daemon shuts down too; before, it was a 409. `/readoutmode` and `/liveview/start` keep a 409 for that, because they cannot tell it from a camera that disconnects in the middle of the command.
- The camera is the fifth and last device class of #2366. The routes of the mount belong to #1847.

**Reasoning:** the same as for the rotator: the person only has to connect the camera. The cause is the one that a new exposure gives, so the app has the words for it.

**Compatibility:** an app from before this change knows the `reason` already and shows its own words for it. An app from after it, on an older rig, still gets the 500.

**Spec ref:** `Endpoints/EquipmentEndpoints.cs` (`StateConflictAs409Async`), `Services/CameraService.cs` (`RequireConnectedClient`); client `lib/util/friendly_error.dart`.

**Related:** #2366, #1847, ADR 0022; tests `DeviceCommandAnswersTest`, `CameraServiceTest`, `CameraServiceLiveViewTest`, client `imaging_actions_notify_test`.

---

## 2026-12-29 — The stop before the meridian comes again after a start or a Resume, and a camera question that is over (#2344)

**Endpoint(s) or area:** the events `telescope.limit_reached` and `sequence.paused`, `GET /api/v1/notifications`. No new routes, keys or events.

**Decision:**
- `MeridianStopWatch` (flip off, `stop_before_meridian_min` set) also re-arms when a run was started or resumed since its last stop, by a person or by the daemon, and when a re-center for a run ended since then (a Resume, the safety resume, the star-lost recovery). If the mount then tracks inside the window, the watch stops it again, pauses the runs, and sends the event and the notification again. A person who only turns tracking on is not stopped again, as before.
- While a plan waits, the notification says "Skip this target, or wait until it is past the meridian. Then resume the plan." It says so also when `runs_paused` is 0 because the run waited for the user already. Without a plan it still says to slew to another target.
- A run that waits with a `camera_turn` question sends `sequence.paused` once more, with `camera_turn` null and a new `current_instruction_description`, when the step or the target that asked is over. The run stays `paused_awaiting_user` until Resume.
- `current_block_name` keeps the target in hand while a run is paused between two steps. Before, it was null then, and the client did not show Skip this target.

**Reasoning:** the go-to of a plan turns tracking on. After a stop by the watch, Resume sent the mount back into the same window, and the watch had already used its one stop.

**Compatibility:** no change for a client. It can see `telescope.limit_reached` more than once for one target.

**Spec ref:** `Services/MeridianStopWatch.cs`, `Services/SequencerService.CameraTurn.cs`, `Services/ISequenceServices.cs` (`RunsSetGoing`), `Utility/CameraTurns.cs`, `Services/SequencePlanBuilder.cs`, `Services/TargetRecenter.cs`.

**Related:** #2344, #2044, #2406; tests `MeridianStopWatchTest`, `SequencerCameraTurnTest`, `SequencerServiceTest`.

---

## 2026-12-30 — The stop before the meridian while a plan waits for a person, with the flip on (#2406)

**Endpoint(s) or area:** the event `telescope.limit_reached`, `GET /api/v1/notifications`, `POST /api/v1/sequences/{id}/resume`. No new routes or keys.

**Decision:**
- With `meridian_flip_auto` true, `MeridianStopWatch` stops tracking and guiding at `meridian_pause_min` before the meridian when every active run waits for a person. That is a person's Pause, a `WaitForUser` step, a `camera_turn` question, a failure that needs the user, and a daemon pause that nothing in the daemon ends any more (a full disk, the clearance limit, a device that did not come back, Dec guiding that ran away). A run that goes on, a flip under way, a Resume that brings the mount back and a pause that the daemon can end itself are left alone. So is a `SwitchFilter` step that waits for a hand swap on the manual filter wheel: that run stays `running`. A wait that begins when the target is past the meridian already, before the flip, is not covered either.
- The stop comes a quarter of a minute later than `meridian_pause_min`, so the flip trigger surely finds the flip due on Resume.
- The event has a new field `plan_waits` (nullable boolean): true for this stop, false with the flip off. `limit` stays `stop_before_meridian`, and `runs_paused` is 0, because the run waited already.
- The notification keeps `related_entity_id` `mount.meridian_limit`. Its `payload` is `{ "plan_waits": true, "tracking_stopped": bool }`. With the flip off it has no payload, as before.
- `resume` after this stop turns tracking on first and waits until the mount is seen to track. A slew that is under way, such as the person's own go-to, ends first. A flip that is due then comes before anything else, with no re-center before it, also when the plan waited in a step before the block that carries the flip trigger. It goes to the plan's target, also when the step that waited is the go-to to that target, and waits until that target is `minutes_after_meridian` past the meridian. When a person moved the mount to a place that crosses the meridian before the target does, the target is centered again first, as the flip would be refused there. When none is due, the target is centered again also when the body says `recenter: false`, because the sky moved on over a mount that stood still. That can bring a mount that the person moved away back to where a flip is due: the flip then comes before the next step, except after a `camera_turn` question, whose own go-to does the centering. When tracking does not come back on, the run goes to `paused_awaiting_user` with the reason in `current_instruction_description`, and no frame is taken. A tracking command that the mount did not follow is taken back, and tracking that a person turns on after that stays on.
- The daemon does not resume such a run by itself: only a person's Resume turns the tracking on again.
- When bad weather parked the mount before the tracking was back, on a rig where the weather leaves the plan to the person (a dome), the next `resume` unparks the mount and goes back to the target first, as after every such pause. A flip that is due there comes before any other step.

**Reasoning:** the flip trigger, which makes this stop otherwise, is asked only between two steps of a plan, and it skips a mount that does not track.

**Compatibility:** an older app ignores `plan_waits` and says "Tracking stopped N min before the meridian." without the word on Resume. A newer app with an older daemon reads no `plan_waits` and shows the flip-off text.

**Spec ref:** `Services/MeridianStopWatch.cs`, `Services/SequencerService.MeridianStop.cs`, `Services/ISequenceServices.cs` (`StopTrackingWhileAPersonIsAwaitedAsync`, `LeaveToThePerson`), `Utility/PauseGate.cs` (`AskFirst`), `Trigger/MeridianFlip/MeridianFlipTrigger.cs`, `Contracts/WsEvents/TelescopePayloads.cs`.

**Related:** #2406, #2344, #2044, #2369, #2409; tests `MeridianStopWatchTest`, `SequencerMeridianStopTest`, `MeridianFlipEndToEndHeldTest`.

---

## 2026-12-30 — A plan asks when nobody can say on which side the mount is past the meridian: `side_unknown` (#2355)

**Endpoint(s) or area:** the event `telescope.limit_reached`, `GET /api/v1/notifications`, `GET /api/v1/sequences/{id}/state`, `POST /api/v1/sequences/{id}/resume`. No new routes or keys.

**Decision:**
- With `meridian_flip_auto` true, a plan that comes to a light frame while the mount tracks past the meridian takes no frame and goes to `paused_awaiting_user` when the daemon neither saw this mount before the meridian nor saw it move to where it points. `current_instruction_description` says why. A flip that is due by itself is made as before, with no question. Darks, flats and a plan that begins with a go-to are not asked about.
- `MeridianStopWatch` then stops tracking and guiding, also with `meridian_pause_min` 0. The event has `plan_waits` true and the new field `side_unknown` (nullable boolean) true. `limit` stays `stop_before_meridian`; `minutes` and `runs_paused` are 0. The notification keeps `related_entity_id` `mount.meridian_limit`, and its `payload` has `side_unknown` true too.
- `resume` turns tracking on and runs the flip routine before the next frame. When the mount is on the right side already, the routine runs once for nothing. When a person sent the mount somewhere with a go-to before `resume`, no flip follows.
- Without a side that was seen before the flip, the check after it cannot compare: `east` from such a driver counts as unknown there.
- `mount-pier-side.json` has a new field `arrived`: the daemon saw the mount move to a place past the meridian. A file without it reads as before.

**Reasoning:** some drivers work the pier side out from the hour angle and say "east" for a mount that never flipped. After a restart that lost the kept side, the plan went on with the tube on the wrong side.

**Compatibility:** an older app ignores `side_unknown` and shows the words for `plan_waits`, which say to press Resume too. A newer app with an older daemon never gets the field.

**Spec ref:** `Services/PierSideWatch.cs`, `Services/MeridianStopWatch.cs`, `Services/SequencerService.MeridianStop.cs`, `Trigger/MeridianFlip/MeridianFlipTrigger.cs` (`AsksAboutTheSide`), `Contracts/WsEvents/TelescopePayloads.cs`.

**Related:** #2355, #2406, #1134, #2356; tests `PierSideWatchTest`, `PierSideRestartTest`, `MeridianStopWatchTest`, `MeridianFlipTriggerLateFlipByTimeTest`.

---

## 2026-12-30 — The collimation verdict says when its size is a lower limit: `at_least` (#2363)

**Endpoint(s) or area:** the event `autofocus.collimation_verdict`, and the notification that goes with it. No new routes, no stored field.

**Decision:** the payload gains `at_least` (bool). It is true when the rings are clearly brighter on the shadow's side (coma of a tilted mirror). `offset_percent` then reads too small, both from the brighter side (the 2026-12-27 entry on `focuser_position`) and from the shadow itself. It is a lower limit for a tilted mirror alone: an obstruction that also sits off center the other way can make the real shift of the shadow smaller. `severity` is the band of that number, with the limits as before, so it is the least it can be: a `slight` with `at_least` can be `significant`. False means that Ara saw no clear tilt, not that the size is exact. The notification and the card then say "at least X %". For such a `slight` they also say "slight or more" and that the collimation should be checked before the person continues.

**Reasoning:** a mirror that was 16 % off read as 10 %, "slight", and nothing outside the help text said that it can be more.

**Compatibility:** additive. An older client ignores the field. A client that finds none shows the size as before.

**Spec ref:** `OpenAstroAra.Image/ImageAnalysis/CollimationEvaluator.cs`, `Services/AutofocusSweepService.cs` (`PublishCollimationAsync`, `NotifyCollimationAsync`); client `lib/models/collimation_verdict.dart`, `lib/widgets/focus/collimation_dial.dart`.

**Related:** #2363, #1134; tests `CollimationEvaluatorTest`, `AutofocusSweepServiceTest`, `CollimationPicturesTest`, `collimation_verdict_test`, `focusing_pane_test`, `simple_focus_panel_test`.

---

## 2026-12-30 — The unattended shutdown counts again after a sign of the person (#2409)

**Endpoint(s) or area:** the countdown of the unattended shutdown (§58.12) and its notifications. No new route, field or event; `openapi.yaml` does not change.

**Decision:**
- A sign of the person (a command, a notification that is dismissed or marked read, a fresh connection of the app) starts the full wait again, for as long as the run is `paused_awaiting_user` because of a failure. Before, it ended the countdown for good. What counts as a sign does not change: not a GET, and not a reconnect with an existing session.
- `resume`, `stop`, `abort`, Emergency Stop and End Night leave no countdown. A `resume` that is held ("Sequence still paused") leaves the run waiting, so the full wait counts from that tap.
- A pause by a person, a `WaitForUser` step, a run that a person's Stop Mount holds, and a profile with `unattended_shutdown_enabled: false` get no countdown from a sign.
- The first countdown posts "Unattended shutdown scheduled" as before. A restart posts nothing. "Unattended shutdown soon" (`warning`, category `safety`) comes 5 minutes before the shutdown with its time. With a wait of 5 minutes or less it comes 10 s after a restart, once until the run pauses anew. When the countdown starts again or ends before the shutdown, the daemon dismisses that notice, because its time is no longer true.
- `unattended_shutdown_enabled` set to `false` during a countdown stops it: no notice and no shutdown. The write itself is no sign. Once it is on again, the next sign starts the full wait.
- A sign during the shutdown ends it at the next step, as before, and the full wait starts again while the run still waits. After a shutdown that ran to its end a sign starts nothing, and neither does a `resume` that is held: only a new pause does.

**Reasoning:** one tap in the evening left the rig powered and tracking all night when the person did not come back a second time.

**Compatibility:** no change of shape. A client that touched the rig once to stop the countdown must now press `resume` or `stop`, or turn the unattended shutdown off.

**Spec ref:** `Services/UnattendedShutdownService.cs`, `Services/SequencerService.cs` (`WaitsBecauseOfFailure`, `StartShutdownClock`), `Services/SequencerService.PanelGuiding.cs`, `Services/SequencerService.FlipResume.cs`, `Services/EndNightService.cs`.

**Related:** #2409, #1712, #2067; tests `UnattendedShutdownServiceTest`, `SequencerServiceTest`, `SequencerFlipResumeTest`.

---

## 2026-12-30 — The guider's calibration record says when it was made under the wrong pier side: `under_wrong_pier_side` (#2355)

**Endpoint(s) or area:** `GuidingTuneRecordDto`: `guider_calibration` in `GET /api/v1/profile/calibration-state`, and `calibrated_tonight` in the Guiding step's status. No new route, reason or event.

**Decision:** the record gains `under_wrong_pier_side` (bool or null). True means that the mount's driver named another pier side than the one the mount was on when the guider calibrated, so the guider stored the calibration under that side. The calibration is right until the mount flips, and wrong after the flip. Null means not known. `guiding_assistant` does not use the field.
- After a restart the daemon reads the field from the profile until it sees a calibration complete. True: the next start of guiding calibrates again, also when the calibration is from an earlier night. False or null: the calibration is used as before.
- A calibration that a person started in the guider is kept in the profile too, at the next guide step. One whose start of guiding failed afterwards is kept when that start ends. Before, both were in memory only.

**Reasoning:** the daemon knew this only in memory. After a restart and the flip, the two sides looked the same, and the guider corrected the wrong way.

**Compatibility:** additive. No client reads the field. A profile without it loads with null and costs no calibration. An older daemon drops it when it writes the profile.

**Spec ref:** `Services/GuiderService.Sequencer.cs` (`CalibrationIsUnderTheWrongSide`), `Services/GuiderService.TonightCalibration.cs` (`RecordCalibratedTonight`, `KeepCalibrationOnceGuiding`), `Contracts/ProfileDtos.cs`.

**Related:** #2355, #1134, #2361; tests `GuiderCalibrationSideRestartTest`, `CalibrationStateStoreTest`.

---

## 2026-12-30 — The cap on the guide scope after the guide darks: `guide_scope_cap`, `sees_only_black` and `cap-off` (#2438)

**Endpoint(s) or area:** `GET /api/v1/equipment/guider` (`GuiderStateDto`), `GET /api/v1/equipment/guider/focus`, `GET /api/v1/profile/calibration-state`, and the new `POST /api/v1/equipment/guider/guide-darks/cap-off` (204). No new event and no new refusal.

**Decision:**
- `runtime.guide_scope_cap` (string or null) is `take_off` from a guide dark build that a person capped the scope for, until the guide camera sees light or the person says that the cap is off (`cap-off`). It is not set when Ara closed a cover itself. It is `still_on` when guiding did not start and the guide camera sees only black. It is kept in the profile, so a restart does not lose it.
- Light is: stars or light in the light check of the guide darks, in a frame of guide focus, or in the look after a start of guiding that failed. It is also a start of guiding that worked, and a frame of the guide camera that Polar Align solved.
- `still_on` is not kept: after a restart of the daemon the value is `take_off` until the next start of guiding that fails on black, or null when the person had said that the cap is off.
- Only black is: no star at all in an exposure of 1 s or more, and a level within half of one pixel's noise of the covered frame. That frame is taken at the end of the build with the new darks in use, because the guider takes its darks off each frame. The camera, gain and frame size must be the same. In any other case the answer is not known, and Ara does not ask.
- When a start of guiding fails, and only while such a cap is known, the daemon takes the two frames of the light check. When they are black, the reason starts with "Is the cap still on the guide scope? The guide camera sees only black." and the guider's own reason follows. It does not refuse or end anything.
- `sees_only_black` (bool) in the guide focus status says the same of the last frame.

**Reasoning:** a person left the cap on after the guide darks. Guide focus, the Guiding step and the plans then failed for 80 minutes, and no message spoke of the cap.

**Compatibility:** additive. An older app shows the question in the reason of a failed start, because that is the daemon's text. A newer app on an older rig finds no field and asks nothing.

**Spec ref:** `Services/GuideScopeCap.cs`, `Services/GuideDarksService.Build.cs` (`LookBehindCapAsync`, `SeesOnlyBlackAsync`), `Services/GuiderService.Sequencer.cs` (`StartGuidingCore`), `Services/GuideFocusService.cs`, `Services/PolarAlignService.cs`; client `lib/models/guider_status.dart`, `lib/widgets/guider/guide_darks_view.dart` (`GuideScopeCapNote`), `lib/state/rig_prompts_state.dart`.

**Related:** #2438, #2321, ADR 0016, ADR 0021, ADR 0027; tests `GuideScopeCapTest`, `GuiderPanelStartTest`, `GuideFocusServiceTest`, `GuideCaptureSeamTest`, `guide_scope_cap_test`.

---

## 2026-12-31 — A stop for the flat panel's cover, and Emergency Stop for the focuser and the cover (#2500)

**Endpoint(s) or area:** the new `POST /api/v1/equipment/flatdevice/halt` (202), `GET /api/v1/equipment/focuser` (`FocuserCapabilitiesDto`), `GET /api/v1/equipment/flatdevice` (`FlatDeviceStateDto`), `POST /api/v1/server/emergency-stop` (`EmergencyStopResultDto`), WebSocket `safety.action_taken` with `action: emergency_stop`. No new event.

**Decision:**
- `flatdevice/halt` stops the cover where it is (ASCOM `HaltCover`). It waits for no other command. It answers 409 `flat-panel-not-connected`, or 409 `flat-cover-cannot-stop` when the driver has no stop. `focuser/halt` answers 409 `focuser-cannot-stop` in the same case, and it ends a travel calibration too.
- `runtime.cover_stopped` (bool, default false): a stop left the cover part way. `cover_open` is false then, and the cover is not closed either. It ends when the cover is told to open or close.
- `runtime.cover_can_stop` and `capabilities.can_halt` (bool, default true): false once the driver has said that it has no stop. ASCOM has no flag for this, so nothing tells it before a stop is tried.
- `focuser_stopped` and `flat_cover_stopped` (bool, default false) in the result of Emergency Stop: it moved and took the stop.
- New tokens in `failed_rungs`: `halt_focuser` and `halt_flat_cover`. A device that is not connected, stands still or has no stop is not a failed rung.

**Reasoning:** Emergency Stop and the app had no way to stop a cover, and Emergency Stop sent nothing to a focuser that moved (PORT_PLAYBOOK §35.3 step 4b).

**Compatibility:** additive. An older app ignores the fields and shows an unknown token as `{step} FAILED`; it reads a stopped cover as closed. A newer app on an older rig gets 404 for `flatdevice/halt`, and the message says that the stop failed.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/paths/~1api~1v1~1equipment~1flatdevice~1halt`; `Services/EmergencyStopService.cs` (`HaltBesideAsync`), `Services/FlatDeviceService.cs`, `Services/FocuserService.cs`; client `lib/state/stop_state.dart`.

**Related:** #2500, #1671, ADR 0011, ADR 0013, ADR 0022, ADR 0025; tests `FocuserAndCoverStopTest`, `failed_stop_test`.

---

## 2026-12-31 — Emergency Stop and the dome: `dome_stopped`, `dome_shutter_closes` and four failed rungs (#2500)

**Endpoint(s) or area:** `POST /api/v1/server/emergency-stop` (`EmergencyStopResultDto`), WebSocket `safety.action_taken` with `action: emergency_stop`. No new route, event or refusal.

**Decision:**
- `dome_stopped` (bool, default false): the dome took the stop, because it turned or its shutter opened.
- `dome_shutter_closes` (bool, default false): the shutter or roof goes on closing. A closing one is not stopped, but for a roof (a dome that cannot turn) while the mount is not known to be parked. When the dome turned while the shutter closed, both were stopped and it closes again; then both fields are true.
- New tokens in `failed_rungs`: `stop_dome` (the stop failed or had no answer, or nobody can say whether the dome turns), `close_dome_shutter` (the close that was sent again did not begin), `read_dome_shutter` (the shutter may be open: the dome does not say) and `roof_left_open` (a closing roof was stopped, because it could hit the mount: it stays part way open until a person closes it).
- A shutter that began to close again and does not read closed within 5 minutes raises a critical notification with the condition `fault.dome`.

**Reasoning:** Emergency Stop sent nothing to a dome. ASCOM has one stop for the turn and the shutter, and a shutter that a stop leaves open lets the rain in, so a closing one finishes. A roof comes down over the mount, so it finishes only over a parked one (PORT_PLAYBOOK §35.3 step 4a). The answer comes long before a shutter is closed, so the alert comes later.

**Compatibility:** additive. An older app ignores the two fields and shows an unknown token as `{step} FAILED`. A newer app on an older rig says nothing of the dome.

**Spec ref:** `OpenAstroAra.Server/openapi.yaml#/components/schemas/EmergencyStopResultDto`; `Services/DomeService.EmergencyStop.cs`, `Services/EmergencyStopService.cs` (`StopDomeAsync`), `Services/SafetyReactionService.Dome.cs` (`CloseTheShutterAsync`).

**Related:** #2500, #1671, #1901; tests `DomeEmergencyStopTest`, `SafetyReactionDomeTest`.

---

## 2026-12-31 — Polar Align does not rate a measurement in which the camera moved: `not_rated`, `camera_moves` (#2519)

**Endpoint(s) or area:** `GET /api/v1/equipment/polaralign/status` (`PolarAlignStateDto`), `polar_align.progress`, `polar_align.stage`, `polar_align.checked`.

**Decision:**
- `check_result` gains `camera_moves` (bool) and its `verdict` gains `not_rated`. Both come together: the axis from where the photos point and the axis from how the photos turned are more than 2′ and three times their noise apart, or the axes of the single turns are that far from the one of the whole sweep. The error values are then the photo turn's, and `total_sigma_arcmin` is at least a quarter of the gap and at least the scatter of the single turns.
- The status and `polar_align.progress` gain `measurement_camera_moves` (bool): the same of the run's latest measurement. While the run adjusts that is the `align` measurement behind the live numbers; the check and each repeat set it too.
- `precision` gains `camera_moves` (bool): true when any of the repeats had it.
- `last_result` gains `camera_moves` (bool): no checklist counts such a result as aligned.
- The drift comparison also takes a repeat test as the latest measured alignment.

**Reasoning:** a guide scope that bends the same way on each turn repeats its wrong answer, so neither the scatter nor a repeat test shows it. The roll of the same solves does, without more motion.

**Compatibility:** additive. An older app does not know `not_rated` and rates the result itself, on the error plus twice the wide uncertainty. A newer app reads a missing flag from an older daemon as false.

**Spec ref:** `Services/PolarAlignService.CameraBends.cs`, `Services/PolarAlignGeometry.cs` (`CameraTurnAxis`), `Contracts/EquipmentDtos.cs`; client `lib/widgets/imaging/polar_error_rating.dart`, `lib/widgets/imaging/polar_flow.dart`; tests `PolarAlignCameraBendsTest`, `PolarAlignServiceTest.CameraBends.cs`, `polar_camera_moves_test.dart`.

**Related:** ADR 0024 rule 13.

---

## 2026-12-31 — Center stops guiding first and starts it again before its job is complete (#2449)

**Endpoint(s) or area:** `POST /api/v1/platesolve/center` and its job (`GET /api/v1/jobs/{id}`). No new field, event or refusal.

**Decision:** guiding that is on stops before the mount moves. When the target is centered, the daemon starts guiding again, and the job reads `running` until the guider guides and has settled. The job is then `complete`, also when the guider did not start: the target is centered, and the guider's own state says that it does not guide. After a job that is `failed` or `cancelled`, guiding stays off, as after a GoTo. A cancel of the job while guiding starts stops the guider again, also when it looks for its star, calibrates or settles. The job waits for that stop for 3 s at the most, so the guider can stop a little after the job ends. A stop of the mount does the same, and the job is then `failed` with "The mount was stopped.". When Ara itself ends the centering to take the mount (the weather, a fault, a shutdown), the job is `cancelled`, as before.

**Reasoning:** the mount moved with the guider still guiding on the star of the old place. The start is a part of the job, so that cancelling the job ends it. The guider program goes on with a start that is cancelled, so the job stops the guider itself.

**Compatibility:** no change of shape. The job can take longer on a rig that guides.

**Spec ref:** `Endpoints/PlateSolveEndpoints.cs` (`CenterWork`), `OpenAstroAra.Sequencer/SequenceItem/Guider/StartGuiding.cs` (`RestartWithoutRun`).

**Related:** #2449, #2362, #2423; tests `CenteringEndpointTest`, `CenterCancelledGuidingTest`.

---

## 2026-12-31 — The safety verdict: `GET /api/v1/safety/verdict`, and `since` in `safety.unsafe` (#2467)

**Endpoint(s) or area:** the new read `GET /api/v1/safety/verdict` (`SafetyVerdictDto`), and the payload of the event `safety.unsafe`.

**Decision:** the read gives the verdict of the last safety poll (every 10 s), over the safety monitor and the weather limits together. It only reports. The poll alone starts a reaction.
- `state` is `unsafe`, `safe`, `notwatched` or `unknown`. `unsafe` is the verdict that the safety reaction acts on, so a source that is lost while it said "unsafe" counts. It stays `unsafe`, with the same `since`, while a reaction still runs, also when the sources read safe meanwhile: the reaction holds `safety.safe` back until it ends, and sends no second `safety.unsafe`. The read never runs ahead of the events.
- `safe` needs every source that watches to read safe. This is stricter than the reaction, which takes one safe source when the other gives no reading. After a restart a station that is not back yet would end an alarm that it had started.
- `notwatched` means that the person took the sources away: disconnected or removed them, or switched the weather limits off. A station also does not watch when it lacks every sensor that the limits need, such as a sky meter: it answered "not implemented" (Alpaca error 0x400) for each. When it lacks some of them, the others count alone. A source that is remembered and not connected since the restart is `unknown`, and so is one that does not answer. A station is also `unknown` while a sensor of a limit fails (every other error) or was not read yet, also when its other sensors read fine. A number over its limit is `unsafe` whatever the others do. This too is stricter than the reaction, which skips a sensor without a number.
- `reasons` are the words of the event. A lost source adds that it gives no reading now. With `unknown` they name the sensors of the limits that give no reading; the list is empty for another cause.
- `since` is the time of the change to unsafe. It stays over a lost reading, and a new change to unsafe has a new one. The event carries the same value, so a client knows the spell it silenced, and which of two is the newer. After a restart of the daemon the time is that of its first unsafe poll.

**Reasoning:** the app heard of unsafe conditions only by the events. An app that was closed, or offline for longer than the replay, showed no alarm on an unsafe rig, and one that missed `safety.safe` rang on.

**Compatibility:** additive. On an older daemon the route is a 404: the app then reads the safety monitor alone, which may start an alarm and never ends one.

**Spec ref:** `Services/SafetyReactionService.Verdict.cs`, `Endpoints/SafetyEndpoints.cs`, `Contracts/SafetyVerdictDtos.cs`; client `lib/services/safety_verdict_api.dart`, `lib/state/alarm/safety_alarm_state.dart` (`readFromRig`).

**Related:** #2467, #1901, ADR 0014, ADR 0027; tests `SafetyVerdictTest`, `safety_alarm_follows_rig_test`, `alarm_after_a_gap_test`.

---

## 2026-12-31 — The Guiding step is refused while something else holds the mount (#2503)

**Endpoint(s) or area:** `POST /api/v1/equipment/guider/tuning/start` and `/stop`, and the `reason` of the `telescope.slew_aborted` event.

**Decision:**
- The start answers the 409 of a person's GoTo while something else holds the mount, before anything is sent: the title `run_in_progress` for a plan, `mount_held` for any other holder, or the reason `polar-align-moving-mount`. The detail names the holder. No `force` gets past it.
- The step aborts only a slew that the mount took from it, or may have taken: a move with no answer, or with a driver error that is no refusal, counts as one. When the mount refused the move, or the move was dropped before it was sent, the step sends nothing and ends as `failed` with the error "The mount did not take the move to the tuning spot.". When somebody else stopped the mount, the step ends and sends no stop of its own.
- `POST /api/v1/equipment/guider/tuning/stop` answers 204 once the step has ended. A move of the step that is not sent yet is taken back. While the mount has not answered the step's move, or a newer one, the request waits for that answer, with no limit of its own. A driver that answers a move only at its end holds the request up that long. `POST /api/v1/equipment/telescope/abort` works meanwhile and ends the wait.
- Emergency Stop, a safety or fault park and the shutdown do not wait for that answer: they take the mount over, whoever's slew it makes.
- A plan or a Center can still start while the step moves the mount. Once its move has reached the mount, or may have, the step ends as `failed` with the error "Something else moved the mount before it reached the tuning spot.", and a stop of the step sends nothing.
- The step's own abort has the reason `guiding_step`. It was `user_request`.

**Reasoning:** the start was accepted during a plan. The move was then refused, and the clean-up aborted the plan's slew as if a person had pressed Stop Mount.

**Compatibility:** a client that starts the step during a plan now gets a 409 at once, where it got a 200 and a failed step before. The app shows the detail. The new `reason` value is additive.

**Spec ref:** `Services/GuidingTuneService.cs` (`StartAsync`, `GuidingTuneRig.SlewAsync`), `Services/TelescopeService.cs` (`ThrowIfMountHeld`), `Services/TelescopeService.HeldSlew.cs`, `Services/MoveAdmission.cs` (`MountHeldRefusal`), `Services/MountStopReasons.cs` (`GuidingStep`).

**Related:** #2503, ADR 0025, ADR 0026; tests `GuidingTuneMoveTest`.

---

## 2026-12-31 — The polar error from guiding leaves the Dec pulses out: reason `dec_pulses` (#2524)

**Endpoint(s) or area:** `PaResidualDto` (`guider.pa_residual`, `runtime.pa_residual`, `GET /api/v1/equipment/guider/pa-residuals`).

**Decision:**
- The figure is the drift of the guide star in the stretches of a run without a Dec pulse. A stretch lasts 30 s or more, and a figure needs 120 s in all. The frame that set off a pulse and the frame after it are left out. Each stretch has its own intercept.
- A run with less ends as `unavailable`. The reason is the new `dec_pulses` when the quiet time is less than half of the clean guiding, else `no_fit`. It has no figure, no `reliable`, no `above_align` and no row.
- In a `done` run `sample_seconds` and `frames` count those stretches. While `measuring`, `sample_seconds` still counts all clean guiding up to `target_seconds`.
- The calibration's Dec rate is no longer read, so the reason `no_calibration` is not sent any more.
- `pa_residuals` gains the column `without_dec_pulses`. A row from before it is listed with `reliable` false, no `above_align` and `dec_pulses_unanswered` true. Its figure stays as it was stored.
- This replaces the hold of 60 s after a Dec reversal and the check for unanswered pulses of 2026-11-22 (#2072).

**Reasoning:** the Dec pulses were added back to the star's offset as if each had moved the star. After a start the gears can swallow the first pulses. On one night a true error of about 18′ then read 48.6′ and 27.8′, both marked reliable. Nothing in the guide data tells a swallowed pulse from a delivered one.

**Compatibility:** the shape does not change. An older app shows a `dec_pulses` run as "n/a" with its general text.

**Spec ref:** `Services/PaResidualEstimator.cs` (`QuietStretches`, `Fit`), `Services/PaResidualTracker.cs`, `Services/GuiderService.PaResidual.cs`, `Services/SqlitePaResidualLog.cs`; client `lib/widgets/imaging/polar_error_rating.dart`, `lib/screens/library/image_library_screen.dart`.

**Related:** #2524, #1311, #1731, #2072, #2525; tests `PaResidualEstimatorTest`, `PaResidualTrackerTest`, `SqlitePaResidualLogTest`.

---

## 2026-12-31 — Who set the Dec guide mode and RA-only dither: `dec_guide_mode_set_by`, `dither_ra_only_set_by` (#2518)

**Endpoint(s) or area:** `GET`/`PUT /api/v1/profile/phd2` gains `dec_guide_mode_set_by`, `GET`/`PUT /api/v1/profile/guider-advanced` gains `dither_ra_only_set_by`: `ara`, `person` or null (not known, which counts as a person's). `POST /api/v1/profiles` without settings. The notices after a meridian flip and after a mount change. No new route or event.

**Decision:**
- The daemon keeps both fields; a `PUT` or the settings of a `POST /api/v1/profiles` cannot set them (the latter gives null). A `PUT` that changes the value makes it `person`; any other `PUT` leaves it as it was. A value applied from the Guiding Assistant is `ara`, by the Guiding step or by a person's Apply, because it comes from a measurement. One that a person had set to the same stays `person`; one with null becomes `ara`, so a mode that an older Ara set is Ara's once it is measured again. It is written once, with the value, so a step that fails or is stopped in between leaves the right one. A share file carries null.
- The Guiding step sets a one-way mode and RA-only dither that are `ara` back (`auto`, false) when the guider's backlash test is `valid` and names no Dec mode. The dither stays RA only while a one-way mode stays, whoever set it. `applied.dec_guide_mode` is then `auto`, and the new `applied.dither_both_axes` is true when the dither went back; Undo puts back the values and who set them, for the Dec mode and the dither only while they are still what the step applied. Where the Dec mode is then not the one from before, the dither goes back only when it suits the mode: RA only with a one-way mode, else both axes. Once a flip ran since the apply, Undo leaves out a one-way mode from before it and the RA-only dither that went with it. `applied.can_undo` is false, and an Undo is the usual 409, once nothing else is left, or once the mount (also another one under the same id) or the active profile is another one. A guider that is gone before it got these values does not fail the step: the profile has them, and the next connect sends them.
- A meridian flip sets a one-way mode that is `ara` to `auto`, in the profile and in the guider, before the mount turns, so no stop, park or fault during the flip leaves it. It stays `auto` when the flip fails. One that is `person` or null stays, and the person gets a warning.
- Once the guider took the Guiding Assistant's results, a stop of the step does not keep them out of the profile, nor the profile's Dec mode out of the guider.
- Another mount sets the Dec mode to `auto`, RA-only dither to false and the Dec backlash compensation to false with its values cleared, whoever set them, also when the profile left one to the guider. They are sent to the guider. The notice gives the old pulse, and says so when the guider does not have the new settings.
- Only one `set_dec_guide_mode` is on its way to the guider at a time, and a push reads the mode when it sends it.
- Guider settings that change while the guider connects are sent once more when it is connected. After a switch of the profile in that time, all of the new profile's are, into its own guider profile.
- A profile copied from the active one keeps the mount's entry of `equipment_identity`, so another mount on the copy is a change. The other devices still start as not seen.

**Reasoning:** a mode set for one mount's backlash guided another mount, and after its flip every Dec correction was dropped. Null is a warning at a flip and not a change, because the mode may be the person's; with another mount everything is reset, because the reason for it is gone.

**Compatibility:** additive. An older app does not send the fields, which changes nothing, and does not show `dither_both_axes`. A profile from before reads as null.

**Spec ref:** `Contracts/ProfileDtos.cs` (`SettingSetBy`), `Services/OneWayDecMode.cs`, `Services/GuiderService.ProfilePush.cs` (`SendTuningChangedWhileConnectingAsync`), `Services/GuidingTuneService.cs` (`ApplyAssistantResultsAsync`), `Services/MeridianFlipExecutor.cs` (`LookAtOneWayDecMode`), `Services/EquipmentIdentityReconciler.cs` (`ResetDecGuiding`), `Services/FileProfileRepository.cs` (`CloneOfLive`).

**Related:** #2518, #1448, #1362, #1589; tests `GuidingTuneServiceTest`, `MeridianFlipExecutorTest`, `MeridianFlipGuiderEndToEndTest`, `EquipmentIdentityReconcilerTest`, `FileProfileRepositoryTest`, `DaemonProfileWriteEventTest`, `GuiderLiveFakeIntegrationTest`.

---

## 2026-12-31 — A rough Polar Align result gives no `above_align` (#2525)

**Endpoint(s) or area:** `PaResidualDto.above_align` (`guider.pa_residual`, `runtime.pa_residual`, `GET /api/v1/equipment/guider/pa-residuals`).

**Decision:** `above_align` is absent when `align_sigma_arcmin` is above 2′ and above half of `align_error_arcmin`. `reliable` then depends on the figure's own uncertainty only. `align_error_arcmin` and `align_sigma_arcmin` are still sent.

**Reasoning:** the limit is twice the combined 1σ. With a result of 19.43′ ± 13.04′ it passed every figure up to 45′, so `above_align: false` said nothing.

**Compatibility:** the field could be absent before. An older app applies the same limit itself, and shows no disagreement in most of these cases.

**Spec ref:** `Services/GuiderService.PaResidual.cs` (`AlignTooRough`); client `lib/models/pa_residual.dart` (`alignTooRough`).

**Related:** #2525, #2524, #2072; tests `GuiderFakeIntegrationTest`, `PolarAlignServiceTest`, `pa_residual_test`.

---

## 2026-12-31 — The newest frame, and the guider build that runs now (#2502)

**Endpoint(s) or area:** the new read `GET /api/v1/frames/newest`, and the new read `GET /api/v1/equipment/guider/calibrationbuild`.

**Decision:**
- `GET /api/v1/frames/newest` gives the frame with the latest `captured_utc` as a `FrameDto`, or a 404 when the catalog has none. A frame that was filed late, such as a recovered one, does not count as newer.
- `GET /api/v1/equipment/guider/calibrationbuild` gives `{"running": ...}`: `dark_library`, `defect_map` or `none`. The guider runs one build at a time. It is Ara's own state, so it answers also while the guider is slow or not connected; `GET …/darklibrary/status` asks the guider and can take up to a minute. Putting back the darks of a build that was cut off is no build, so it reads `none`.

**Reasoning:** the client learned of both by events alone. An app that was closed, or away for longer than the replay, showed no frame until the next one, and showed "Building" for a build that had ended. The list `GET /api/v1/frames` is ordered oldest first, with an offset as its cursor. A new sort option there would be ignored by an older daemon, which would then give the oldest frame as the newest.

**Compatibility:** additive. An older daemon answers 404 to both: the client then changes nothing.

**Spec ref:** `Endpoints/ImageEndpoints.cs`, `Services/SqliteFrameRepository.cs` (`GetNewestAsync`), `Contracts/EquipmentDtos.cs` (`CalibrationBuildDto`, `CalibrationBuilds`), `Endpoints/EquipmentEndpoints.cs` (`CalibrationBuildAsked`), `Services/GuiderService.DarkLibrary.cs` (`CalibrationBuildNow`); client `lib/state/rig_read.dart`, `lib/state/imaging/newest_frame_state.dart`, `lib/state/guider/guider_build_activity_state.dart`.

**Related:** #2502, #2467; tests `SqlitePaginationHasMoreTest`, `GuideDarksOnGuiderTest`, `read_again_on_return_test`, `newest_frame_state_test`, `guider_build_activity_test`.
