# Simple Mode: design brief

Shaped 2026-11-01 (`/impeccable shape simple-mode`). Paperclip: ALP-4810. Rendered reference: [`design/preview/ara-design-preview.html`](../preview/ara-design-preview.html), Simple Mode toggle. Visual rules live in `DESIGN.md` ("Simple Mode: Image First"), and product decisions live in `PRODUCT.md`. The first layout, with a rail on each side (approved 2026-11-01, still what the rendered reference shows), was replaced on 2026-12-24 by the phone's layout on every device; the lines below say what holds now, and `DESIGN.md` "Simple Mode's layout: upright and sideways" has the details.

## Job and audience

- **Who:** ASIAir-style imagers who want the rig to just work. They are at the telescope or on the couch, at night, often half dark-adapted.
- **Job:** get from "rig on" to "imaging running", then watch the night.
- **Kind of screen:** an operational screen, so being clear at a glance matters more than visual flair.

## Outcome

- **Success:** a user who never opens Standard Mode can polar-align, find a target, focus, check a preview, start a simple plan and monitor it until morning.
- **What makes it Ara:** decided in ADR 0009.

## Direction

- **Image first:** the latest frame fills the screen.
- **Simpler than ASIAir, not a copy of it.**
- **Controls:** they float on translucent panels, in one layout with two arrangements (since 2026-12-24): **upright** on a phone, and on a tablet that is rotated; **sideways** on a phone or a tablet on its side, and always on a computer:
  - **top:** a status strip upright, a banner sideways (devices, Night mode, Settings), with the attention banner centred under it when needed;
  - **top-left:** one status card: the status lines first (what the rig is doing, one per source), then the message pills (results, errors, questions) behind hairlines, as wide as its widest line up to 420 px; see `simple-mode-pills.md`;
  - **one bar**, along the bottom upright and down the right sideways: the menu button (names the mode or page that shows), Sky Map, the shutter, the settings chip (the current mode's options under the settings icon: "5 s · 100" in Preview, "Auto" or "Manual" in Focus) and STOP;
  - **Emergency Stop:** the last control of the bar on every device, a 60 px red square with an octagon and STOP, with a 2 s hold; a 2 s hold on any shutter is Emergency Stop too (#1911);
  - **the menu:** every mode, then the pages (Library, Stats, Sky Album, Monitor, Best) and Info, a switch that shows the last frame's facts in a card;
  - **guiding and the histogram:** upright a row above the bar, each once it has data (a lone one fills it, both split it equally with guiding on the left); sideways in the line under the banner;
  - **panels** (the menu, settings, a mode's panel, a device window) are sheets that stand on the bar upright and open beside it sideways; they never move it.
- **Fixed slots:** nothing shifts when state changes; a panel with no data is not drawn.
- **Immersive view:** clicking the image hides every panel, and upright Emergency Stop too (sideways the bar keeps it); the status pill and any alert stay. Clicking again brings them back.
- **Status strip:** only connected devices show.
- **Sky Map:** Standard Mode's sky, with the same default layers and the same saved layer and catalog choices (2026-12-16; before that a dark star chart of its own, #1647). Its cards, pick, search and framing stay Simple Mode's.
- **Unchanged:** colours, status dots and Night-mode behaviour are as in Standard Mode. Emergency Stop does the same thing with the same 2 s hold, but Simple Mode's copy is its own: a compact STOP square with an octagon and a ring, filled #D32F2F so its label reads at 4.5:1 (WCAG 2.2 AA), and keyboards press it twice instead of getting the confirm dialog.

## Scope

- **One screen:** a mode grid with Autopilot · Preview · Focus · Polar align · Plan.
- **Settings:** the strip's gear opens a menu: System (the server's figures: storage free, CPU, memory, uptime), the rig and profile with Change profile and Change rig, and All settings, which opens Settings over Simple Mode. Device dots and ⌘, open Settings over Simple Mode too. The strip's Switch look button, between Night mode and Settings (#1677, 2026-11-09), or its hit in search is the way to Standard Mode.
- **Getting in:** the Switch look button in Standard Mode's top-right cluster, between Night mode and the gear, or the same words in search. Until 2026-12-16 it needed Settings → System → Experimental → Simple Mode.
- **Plan** (named Run until 2026-11-02): a quick plan builder only. It sets exposure and frame count per filter for the current target, and autofocus, dither and flats follow the profile's defaults. The sequence editor stays in Standard Mode only.
- **Phones:** they run Simple Mode only, with no Sequence tab, once Simple Mode exists. Until then, PR #1474's phone layout stands.
- **Desktop default:** decided in ADR 0009.
- **Standard Mode layout untouched** (while Simple Mode was being built; replaced on 2026-12-15 by ADR 0027: a feature works in both looks)**:** Standard Mode keeps its current layout (PR #1474's shell), and its look stays as on master. Approved exceptions that reach it: the Emergency Stop's 2 s hold and its cooler-off rung (ALP-4812), the Simple Mode icon in the top-right cluster, and the daemon-side plan changes both shells share (cooling while slewing, focus before centring, plain step names). Everything else lands in Simple Mode only.

## On the image during a run

| Where | What |
|---|---|
| Top | Status strip (upright) or banner (sideways): device dots, Night mode, Settings (menu: System, rig and profile, All settings) |
| Top-left, under the strip or banner | Status card: status lines, then message pills (results, errors, questions) |
| Bottom-right, above the bottom row (upright only) | Plan squares (the running plan in the corner, queued plans to its left); sideways the settings button counts the frames |
| Across the column upright, bottom-right beside the bar sideways | Info card (when on) |
| Centre, under the strip | Attention banner, when something needs the person |
| The bar (bottom upright, right sideways) | Menu, Sky Map, shutter, settings chip, STOP |
| Above the bar upright, under the banner sideways | Guiding graph (RMS, RA/Dec trace) and histogram |
| On the bar upright, beside it sideways | Plan's sheet; Night done when the plan finishes |

## Interaction

- **Size:** targets are at least 44 px, with 14 px text.
- **⌘K search:** finds every setting, including ones Simple Mode hides, and opens them in a sheet over Simple Mode without leaving it.
- **Night mode:** every panel must still read through the red filter.
- **Shortcuts:** ⌘, / Ctrl+, opens Settings; ⌘. / Ctrl+. asks, then stops a running plan on a second press within 3 s; Tab reaches the bar, the shutter and the plan squares, and Enter or Space presses them. The immersive view toggles only by clicking the image.

## Mode screens (decided 2026-11-01)

Where a line below names a rail or a centred sheet, read the bar and its sheets (2026-12-24): the bar has the mode's name, the shutter and the chip, and every panel, Plan's too, stands on the bar upright and beside it sideways.

- **Mode order:** Autopilot · Preview · Focus · Polar align · Plan (Target folded in, Run renamed Plan, Autopilot added, 2026-11-02). Autopilot walks Focus → Polar align → Plan with a step strip, each step handing over to the next; Preview offers it while nothing is done tonight. On the right rail Polar align reads "P.A." and Autopilot "Auto" (the full names don't fit 60 px); the mode grid spells them out. Autopilot marks a skipped step amber and a done one green; its chip names the step whose settings it shows.
- **Mode panels:** every mode except Preview opens its panel to the left of the right rail, a floating card like the settings popover, level with the rail's top. Plan uses a centred sheet instead (decided 2026-11-01).
- **Preview:** shoot and loop, from the right rail: the shutter and the settings chip (Exposure, Gain, Filter, Loop/Single). The last frame's facts (HFR, stars, exposure · filter, gain · offset, clipped) come from Info. Single saves the frame (the daemon registers every Take One); Loop is live view and saves nothing. No Save frame button.
- **Polar align:** the polar-align camera's frames fill the image while it runs (nothing drawn on them). The shutter starts the routine and its red square stops it (Loop or Single). The mode panel holds Exposure and Loop/Single, and while it runs the error, the zone (under 10′ green, under 60′ amber, otherwise red), the bullseye, the altitude and azimuth turns, Take frame (Single) and Done, the blue main button. The rail reads "P.A."; the chip reads "45 s" over "Single" (two lines under the settings icon). A bolt turned the wrong way gets an amber line saying so.
- **Focus:** a zoomed star with its HFR ring top-left; the mode panel shows the HFR, the focus curve, the position and four nudge steps. The shutter follows the chip: Auto starts autofocus (its red square cancels), Manual takes frames (decided 2026-11-02). The Bahtinov helper is backlog (ALP-4874).
- **Plan:** the quick plan builder as a sheet centred over the image between the status pill and the bottom row, the rails still visible (on a wide window tonight's best sits in a column beside the plan): tonight's best, the target (a search, or Pick in Sky; Sky's card offers Image this), a row per filter (frames split the target's dark hours), then Add to queue and Create and start (Start now once a queue exists). Add to queue keeps the sheet up for the next pick. The queue is decided in ADR 0010; plan squares in the bottom-right corner line up right to left as far as there is room (then a "+N" square), each with the target's catalog tag, frames of its total, filter and sub, and time; any square opens the queue panel beside the rail, where a tap edits a target's rows, × deletes one that hasn't started, and Add target opens the sheet. Info and System are fact tiles in the bottom-left corner. The shutter starts the plan (play, white ring), pauses it at once (pause bars): the frame in hand is stopped, not saved, and taken again on Resume (#2172); resumes it (play, amber ring). To keep the frame in hand, Pause after this frame, a button under the plan, lets it finish and then pauses (while it waits, the shutter stays live and reads Pause; a tap pauses now and the frame in hand is stopped); Stop plan… in Plan's panel stops the plan after an in-place question, and a 2 s hold on the shutter is Emergency Stop (decided 2026-11-02: the shutter always starts; #1911).
- **Plan finished:** a Night done summary, in the same centred sheet: times, duration, how it ended and where it stopped, frames per filter for each target, then New plan (integration, best HFR, issues, flats and mount parked still to come).
- **No rig / no frame:** the stars-only wallpaper behind a Connect to your rig card (Sky shows tonight's planetarium) (discovered rigs, Add by address). Device dots go grey, the mode name dims, and Emergency Stop shows disabled.
- **Always visible in both modes:** Emergency Stop (except in the upright immersive view), the attention banner, device status dots, Night mode and the Simple Mode ↔ Standard Mode switch.

## Errors, horizon and the way out (decided 2026-11-01)

- **Errors inside a mode** (plate solve failed, autofocus failed, slew failed): while the person works a mode, the error shows inside that mode's panel, naming the cause and the fix, with a Retry (for example "Too few stars in a 2 s frame", then "Retry with 10 s"). During an unattended run the same errors use the centred attention banner.
- **Below the horizon (including the custom horizon):** Go to is disabled with the reason ("Below your horizon until 22:40"), and "Go to at 22:40" waits, then slews and centres on its own. In Plan such a target can be queued but not started: its square reads "rises 22:40" and the shutter waits for it (the app holds the start; the daemon waiting itself is ALP-4857).

## Still open

### Missing for a full night (2026-11-02, Paperclip)

What still keeps a whole night out of Simple Mode once the parity gaps and pills (ALP-4825) are done. 1, 2, 9 and 4 make a first full night possible; the rest make nights better.

1. **Connect to the rig** without Standard Mode: the Connect to your rig card, auto-connect from the profile, profile pick (ALP-4858).
2. **Wait for dark, stop at dawn, park:** the daemon first (ALP-4857), then Plan (ALP-4859).
3. **A real queue:** several plan squares, live append to the running plan, dawn ends the queue (ALP-4860). The app side is built (2026-11-02); dawn ending the queue waits on ALP-4857, and reordering beyond Start now isn't built.
4. **First-time rig setup:** site, camera details, guider pick and calibration, once per rig (ALP-4861).
5. **Calibration frames:** darks and bias beyond the auto-flats prompt (ALP-4862).
6. **Camera cooling and dew:** a camera tile and a dew pill (ALP-4863).
7. **Remember tonight's progress** across a relaunch, and a permanent pier in the rig's profile (ALP-4864).
8. **Phone layout** (ALP-4865).
9. **A night on the rig** to verify everything built so far (ALP-4866).
10. **Bahtinov mask helper** in Focus on Manual, as Standard Mode's Smart Focus has (ALP-4874).

- Exact copy for every state and error, written against the daemon's real failure reasons.
- Where the attention banner goes while the Info line is showing (both sit under the strip).
