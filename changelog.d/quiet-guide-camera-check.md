### Fixed

- **No more false "Equipment error" about the guide camera**: when AlpacaBridge restarts, it closes the guide camera until the guider takes its next picture. Ara then posted a critical alert, "failed to query camera pixel size", each time it connected to the guider. Ara does without that value, so it now stays quiet, and the guider opens the camera again by itself when guiding starts.
