### Added

- **Shut down or restart the rig's computer from the app** (#1901): a power button directly right of the settings gear, in Simple Mode, on a phone and in Standard, opens the same window in both looks. It names the plan that would be lost, lists what happens (also that a camera Ara lost contact with may still be cold), and asks about the mount: leave it where it is (chosen already), send it Home, or park it. The mount never makes a move you did not choose, and its tracking is always off before the power goes. The window shows each step, can be closed while the rig goes on by itself, and has Cancel until the computer goes down. It says "You can switch the power off" only a minute and a half after the rig left the network, and says so when the rig did not go down. "Restart instead" restarts the computer and waits until the rig is back. A lost link during a shutdown is no alarm: no "Rig not connected", and Standard does not go back to the profile screen. English and Brazilian Portuguese.

### Changed

- **On Android, the back swipe is the same as the Back button everywhere in the app** (#1901): it closes what lies on top, such as the shutdown window, and never the page under it. The page no longer shrinks under your finger while you swipe.

### Added (Daemon)

- **End Night takes the person's choice for the mount** (#1901): `POST /api/v1/end-night` takes `mount` (`leave`, `home` or `park`) and `restart_host`. With `mount` the mount makes no other move, and tracking counts as off only when the mount itself reads so. When the chosen move fails or tracking is not confirmed off, the action ends at once in the new state `stopped`: the computer stays on, the camera keeps its cooling, and a critical notification says why. A plan started during the warm-up also keeps the computer on. `GET /api/v1/end-night/status` says with `host_actions` what the computer can do; one without the helper is refused with the new `host-action-unavailable` cause before anything runs, and a start while an update installs or a drive is formatted or checked with `host-busy`. A `POST` without a body does what it did.
- **A helper unit that restarts the computer** (#1901): the package installs `openastroara-reboot.service`, owned by root, and a polkit rule that lets the daemon start that one unit and nothing else, like the one that shuts the computer down.

### Changed (Daemon)

- **A camera warm-up that was cut short reads as failed** (#1901): when the camera refused a step of the warm-up, the cooler went off early and End Night still called it done. And with a camera that Ara lost contact with, End Night said that no warm-up was needed; now it says that the camera may still be cold.
- **Emergency Stop ends a shutdown from the moment it is pressed** (#1901): a hung device that held up the stop could let the computer go down first.
- **The rig's computer going down is no longer a fault** (#1901): the bridge and the guider stop with the computer, and the daemon took that for lost devices: it asked for a restart of the guider and started a mount recovery that ends in a park. From the moment the power off or the restart is sent, and while the daemon itself stops, a lost device now causes no restart, no reconnect, no park and no alert. When the computer stays on after all, a device that is really lost is reported and handled as always.
- **The daemon stops in about a second with the app open** (#1901): it waited 30 seconds for the app's open connection on every stop, restart and update.
