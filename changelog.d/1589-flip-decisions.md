### Breaking changes

- **An app that was not updated cannot save Stop before meridian off the new list** (settings, #1589): the rig now takes only 5, 10, 15, 20 or 30 minutes and refuses any other value (400). An older app still loads and saves the safety settings, because the rig serves an allowed value, but typing another number there, 0 included, fails to save. **After upgrading:** update the app to pick from the list.

### Changed

- **Stop before meridian is a choice of 5, 10, 15, 20 or 30 minutes, and can no longer be off** (meridian handling, #1589): Ara stops tracking this long before the meridian so it can flip before the mount stops on its own; a flip that always works is worth a few minutes of imaging. Settings → Unattended running → When to stop and Simple Mode's Mount window both offer the list. A saved profile, a profile switch or an imported profile with another value reads as the next choice up (0 to 4 become 5, 7 becomes 10, anything over 30 becomes 30). Because the pause is never 0, Resume after a failed flip now waits out the meridian pause for every profile, not only the ones that had a pause set.
- **A failed plate solve is tried again at once** (plate solving, #1589): Ara used to wait 2 minutes between tries. Settings → Imaging → Plate Solving has a new **Wait between tries (s)** row (0 by default) for anyone who wants a wait. The row that was called "Max iterations" is now **Solve tries**, which is what it always did.
- **After a meridian flip with flip safety on, Ara makes up to 5 plate solves back to back** (meridian handling, #1589): if none works, it alerts you and pauses. A solve that says the scope is more than 2° from the target alerts and pauses at once, and Ara no longer syncs the mount to such a solve.
- **The alarm for a mount that stops tracking near the meridian names both fixes** (meridian handling, #1589): when the mount stops on its own before Ara pauses for the flip, the alarm says to set Stop before meridian longer or the mount's own meridian limit later, then press Resume. When no choice could help (the mount stopped more than 30 minutes before the meridian, or the pause is already 30 minutes), it names only the mount's limit. The Auto meridian flip help says the same.

### Fixed

- **Centering and plate solving follow Use blind solve as fallback** (plate solving, #1589): with the switch off, centering, Center and Rotate, the Solve button and center after drift no longer fall back to slow whole-sky solves.
