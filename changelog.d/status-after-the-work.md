### Fixed (focus offsets)
- **A calibration of the filter offsets is over only when the reference filter is back**: after a Cancel, a failure or the last measurement the calibration already read "cancelled", "failed" or "complete" while the filter wheel and the focuser still moved, and filters that were not reached could stay on "Waiting". It now reads "running" until both are back in place. Until then Ara does not start autofocus or a new calibration, does not save the offsets, and tells an updater that the rig is busy. A Cancel is still answered at once.
- **Calibrate pressed again right after a Cancel does not get stuck**: the new calibration was refused, but it stayed on "running" for ever and could not be cancelled, and autofocus was refused until Ara Server restarted. A refused calibration now leaves nothing behind.

### Fixed (run)
- **A Resume right after a pause goes back to the target**: the run read "paused" a moment before Ara had noted which target it paused on. A Resume in that moment went on without putting the mount back on the target, or, after a failed meridian flip, left the mount where it was. When Ara could not bring the mount back and paused again, a Resume in that moment did nothing. A Resume could also be followed by the announcement of an unattended shutdown although you were there.
- **A lost guide star reports a skip only when something was skipped**: with "skip the target" as the reaction, Ara said "current target skipped" also when no step of the plan was running yet.

### Fixed (devices)
- **A device shows its new value at once after a command**: when a command came just as a regular refresh ended, the camera or the mount could show the old value until the next refresh, up to 2 seconds later.
