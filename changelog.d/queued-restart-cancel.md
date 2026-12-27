### Added

- **A restart of Ara Server that waits can be seen and cancelled in the app** (#1951): after **Restart when idle** the card on Logs & bug report reads "Restarts when the rig is idle", with **Cancel**. It shows the same when another device asked for the restart, or when you open the page later. It is the same page in Simple Mode, on a phone and in Standard, now in English and Brazilian Portuguese.

### Fixed

- **"Restart when idle" no longer says "Queued" when the rig restarts at once** (#1951): the message now follows the rig's answer.
- **"Restart when idle" now also waits for an exposure, guiding, a slew and an update** (#1951): before, it waited only for a plan, polar alignment, centering and other routines, and restarted in the middle of the rest, so a single exposure was lost. Now it also waits for a single exposure, a frame that is still being saved, guiding by itself, a dark library that is being built, a slew and a package install. A mount that only tracks does not hold it.
- **A restart that has to wait after all shows on the card again** (#1951): when new work, such as automatic flats, started in the two seconds after the rig announced its restart, the rig waited for it but did not say so. Now the card shows it, and **Cancel** works.
