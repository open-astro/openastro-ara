### Fixed (focus offsets)
- **A calibration of focus offsets ends when a manual filter wheel takes the place of the motorised one**: the return to the reference filter waited for a hand swap without a time limit, and a Cancel did not end it. The calibration now ends and says why the reference filter is not back.

### Fixed (run)
- **A Resume right after a pause goes back to the target**: the run read "paused" a moment before Ara had noted which target it paused on. A Resume in that moment went on without putting the mount back on the target, or, after a failed meridian flip, left the mount where it was. When Ara could not bring the mount back and paused again, a Resume in that moment did nothing. A Resume could also be followed by the announcement of an unattended shutdown although you were there.
- **A paused run says at once what you have to do**: on a busy SBC the app could show a pause with the text of the step before, for example "Resuming guiding", and not yet "Guiding did not come back after the flip, check the guider, then press Resume". Two texts that came close together could also swap, and then the older one stayed for the whole pause.
- **A lost guide star reports a skip only when something was skipped**: with "skip the target" as the reaction, Ara said "current target skipped" also when no step of the plan was running yet.

### Fixed (devices)
- **A device shows its new value at once after a command**: when a command came just as a regular refresh ended, the camera or the mount could show the old value until the next refresh, up to 2 seconds later.
