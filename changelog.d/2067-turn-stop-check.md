### Fixed (polar align)
- **Polar Align makes sure the mount has stopped before it takes a photo** (#2067): after each turn Ara now watches the mount until it stands still, as NINA does. If a stop command gets lost or hangs on a weak Wi-Fi link, Ara sends it again. A slow or missing answer from the mount is asked for again and does not end the run, and an old position that the mount's driver repeats while the link hangs does not count. If the mount keeps turning, or Ara cannot see it stand still within 20 seconds, Polar Align stops the mount, ends and says why. A mount that stops normally takes no longer than before.
- **A mount that does not answer when Polar Align starts its motor is stopped** (#2067): Ara waits up to 10 seconds, sends a stop and ends the run. Before, the motor could run on with nothing to stop it.
- **The log says which mount command was slow** (#2067): Polar Align writes how long each motor command and the wait for the mount took, and the mount service names any motor command that takes a second or more.

### Fixed (mount)
- **A motor or stop command that gets no answer is given up after 8 seconds** (#2067): before, Ara waited 100 seconds and then sent it again, so an old stop could end a later move.
