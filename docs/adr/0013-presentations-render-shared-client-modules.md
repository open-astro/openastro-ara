# Presentations render shared client modules

Status: proposed

## Context

ADR 0009 says that behaviour both presentations need lands in the daemon or in shared client state. On 2026-11-08 three concepts had not followed it. The rules for commanding a device (ask first, in flight, confirmed, refused) lived in widget State and were written per device in Simple Mode and again in Standard Mode's filter picker. The Polar Align Routine was written twice, and the two copies had drifted: only Standard Mode coalesced frame loads. The Guider's equipment choice was held by three surfaces, and the rule that the Guide Camera's UniqueID travels with the pick lived in a review comment. None of these could be tested without pumping a widget. The pilot ([#1760](https://github.com/open-astro/openastro-ara/pull/1760)) moved the filter wheel, the Polar Align Routine and the Guider's discovery and UniqueID lookup; the other four devices and the Guider pick itself have not moved.

## Decision

We decided (2026-11-08, [#1698](https://github.com/open-astro/openastro-ara/issues/1698)) that each of these concepts is one module in client state, and that Standard Mode and Simple Mode only render it. The device-command module owns ask first, intent in flight, stall detection and the refused or busy outcome. Both presentations ask before a park, a rotator move, a filter change, a flat panel change or a dome move while a plan runs; Emergency Stop and halts never ask. A move with no motion seen in the device's first stall time fails, and motion seen arms a longer backstop (10 s and 45 s for the filter wheel, which pilots the module). The Polar Align Routine module owns hydration, settings with rollback, coalesced frame loads and busy and error state. The Guider's equipment choice module owns discovery, friendly names, the UniqueID and the pick written to settings, for all three surfaces; its "can this be pushed" verdict stays a client mirror of the daemon's rule, so a picker can answer with no rig.

## Rules

1. A device window, panel, picker or command palette action renders the device-command module's phase and holds no timer, pending target or ask-first state of its own. Scope: `client/openastroara_client/lib/screens/simple/simple_device_windows.dart`, `client/openastroara_client/lib/widgets/imaging/exposure_controls_panel.dart`, `client/openastroara_client/lib/screens/settings/panels/equipment_rotator_panel.dart`, `client/openastroara_client/lib/screens/settings/panels/equipment_dome_panel.dart`, `client/openastroara_client/lib/screens/settings/panels/equipment_flat_panel.dart`, `client/openastroara_client/lib/screens/settings/panels/equipment_mount_panel.dart`, `client/openastroara_client/lib/widgets/command_palette.dart`. Checked by: review (a migrated device whose widget State holds a stall timer, a pending target or an asking flag).
2. In both presentations a park, rotator move, filter change, flat panel change or dome move asks first while a plan runs, and Emergency Stop and halts never show that question; the hold and the keyboard confirmation on Emergency Stop guard against an accidental press and stay. Scope: `client/openastroara_client/lib/screens/simple/simple_device_windows.dart`, `client/openastroara_client/lib/widgets/imaging/exposure_controls_panel.dart`, `client/openastroara_client/lib/screens/settings/panels/equipment_rotator_panel.dart`, `client/openastroara_client/lib/screens/settings/panels/equipment_dome_panel.dart`, `client/openastroara_client/lib/screens/settings/panels/equipment_flat_panel.dart`, `client/openastroara_client/lib/screens/settings/panels/equipment_mount_panel.dart`, `client/openastroara_client/lib/widgets/command_palette.dart`, `client/openastroara_client/lib/widgets/emergency_stop_button.dart`. Checked by: review (a listed move on a migrated device with no ask, or a stop or halt that shows the plan-running question).
3. The Polar Align Routine's hydration, settings, frame loads and busy and error state live in one module, and its frame loads are coalesced in both presentations. Scope: `client/openastroara_client/lib/widgets/imaging/polar_align_panel.dart`, `client/openastroara_client/lib/screens/simple/simple_polar_panel.dart`, `client/openastroara_client/lib/state/polar_align/polar_align_routine_state.dart`. Checked by: review (a presentation that loads a frame or saves the routine's settings itself, or sends a routine command outside the module's busy and error wrapper).
4. A Guider equipment pick writes the Guide Camera's UniqueID on all three surfaces, through the one module. Scope: `client/openastroara_client/lib/widgets/guider/guider_setup_wizard.dart`, `client/openastroara_client/lib/screens/settings/panels/equipment_guider_panel.dart`, `client/openastroara_client/lib/screens/wizard/screens/screen_guiding.dart`, `client/openastroara_client/lib/screens/wizard/wizard_save.dart`. Checked by: review (a surface that holds its own discovered names or writes a pick by hand).

## Alternatives rejected

- **Ask first only in Simple Mode**: leaves Standard Mode as it is, but a move that disturbs a plan is the same risk in either presentation.
- **Ask first on every device command**: also covers slews, focuser moves and cooler changes, but interrupts a screen built for direct control.
- **Keep ask first out of the module**: a smaller module, but five copies of the rule stay.
- **One 10 s stall timer**: simpler, but a slow wheel reports a failed change while it is still turning.
- **Ask the daemon for the "can this be pushed" verdict**: one rule and no mirror, but a new route, and a picker could not answer with no rig.

## Consequences

- The rules are tested with a fake device or client and no widget.
- Standard Mode gains a question it never asked, which also goes beyond the Simple Mode brief's line that other changes land in Simple Mode only.
- Simple Mode gains coalesced frame loads, and first-run Guider setup gains the UniqueID pin.
- Simple Mode stops importing a Standard Mode panel file for the routine's helpers.

## How to reverse

Move each module's state back into its widgets, one copy per presentation or surface, and rewrite the tests as widget tests. Removing Standard Mode's question is separate and cheap.

## Links

- [#1698](https://github.com/open-astro/openastro-ara/issues/1698) (the pilot), [#1860](https://github.com/open-astro/openastro-ara/issues/1860) (the other four devices and the Standard Mode question), [#1861](https://github.com/open-astro/openastro-ara/issues/1861) (the Guider pick)
- [#1308](https://github.com/open-astro/openastro-ara/issues/1308) (the Guide Camera pinned by UniqueID)
- ADR 0009
