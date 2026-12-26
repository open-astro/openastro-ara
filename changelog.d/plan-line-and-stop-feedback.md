### Changed

- **Plan's line says which frame is taken** (#1911) (client): "Frame 4 of 30 · M 31 · 42 s left" in place of the rig's own "Exposure 120 s LIGHT — 4/30". Simple shows it in the status card at the top left, Standard in the line under the progress bar of Sequence. The other steps of a plan (a slew, centering, a flip) read as before, and so does a run that was started elsewhere.
- **Emergency Stop says that it is on its way** (#1911) (client): the first line of Simple's status card and the top line of Monitor read "Stopping the mount and the camera…" until the rig has answered. On a phone held sideways, the header of an open panel and the full picture say it too.
- **Send again after a stop that failed** (#1911) (client): when Emergency Stop did not reach the rig, or one of its steps failed, the message has a **Send again** button. One press sends one more stop. It is in both looks and on Monitor.

### Fixed

- **Monitor's countdown moves each second** (#1911) (client): in a long frame it stood still for up to 15 s and then jumped.
- **The app no longer gives up on an Emergency Stop too early** (#1911) (client): it waited 3 minutes for the answer, but a rig with many devices that do not respond can need a little more than 4. It now waits 5.
