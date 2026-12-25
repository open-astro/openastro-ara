### Fixed

- **No more false guide camera alerts after AlpacaBridge restarts**: a restart closes the guide camera until the guider takes its next picture, and then the guider opens it again in about 3 seconds. Ara posted up to three critical alerts about that: "failed to query camera pixel size", "Guide camera dropped" and "cannot capture single frame when capture is currently active". With no sequence running, Ara now tells you about the camera only if it is still gone after 15 seconds. Ara also sees the camera is back from the guider's own pictures, in seconds instead of a minute.
