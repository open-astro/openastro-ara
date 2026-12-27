### Fixed (polar align)
- **Stopping the Polar Aligner always ends**: on a busy rig computer a Stop or an Emergency Stop could wait for ever, or fail with an error of its own, when the base did not confirm the stop in time. It now always ends and says that the stop is not confirmed.

### Fixed (guiding)
- **A run paused for a lost guide star keeps trying to recover**: in two cases Ara stopped trying, and the run stayed paused unless the guider found its star by itself. One: the star came back for a moment and was lost again before guiding had settled. Two: the first re-center failed at once, and the guider's word about the stop that Ara itself had made came a little later.

### Fixed (plate solving)
- **A new star database is seen at once**: when Ara looked at the folder in the same moment as a file arrived there, it could go on saying that there is no star database until the folder changed again or the server restarted.

### Fixed (daemon)
- **The server stops cleanly**: its check for dew could run once more after the server had closed it. The server then ended with a crash report, not with a normal stop.
