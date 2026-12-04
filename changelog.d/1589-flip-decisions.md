### Breaking changes

- **An app that was not updated cannot save Stop before meridian off the new list** (settings, #1589): the rig now takes only 5, 10, 15, 20 or 30 minutes and refuses any other value (400). An older app still loads and saves the safety settings, because the rig serves an allowed value, but typing another number there, 0 included, fails to save. **After upgrading:** update the app to pick from the list.

### Changed

- **Stop before meridian is a choice of 5, 10, 15, 20 or 30 minutes, and can no longer be off** (meridian handling, #1589): Ara stops tracking this long before the meridian so it can flip before the mount stops on its own; a flip that always works is worth a few minutes of imaging. Settings → Unattended running → When to stop and Simple Mode's Mount window both offer the list. A saved profile, a profile switch or an imported profile with another value reads as the next choice up (0 to 4 become 5, 7 becomes 10, anything over 30 becomes 30). Because the pause is never 0, Resume after a failed flip now waits out the meridian pause for every profile, not only the ones that had a pause set.
