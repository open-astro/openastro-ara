### Fixed (guiding)
- **A guider that restarts cleanly in the middle of a guided frame no longer leaves the run unguided** (#1134): when the guider was shut down in the normal way during a run (a service restart, a package update), Ara read its last "guiding stopped" as a stop somebody had asked for. It let the frame in progress finish unguided, counted it, and went on with the run without starting guiding again. Ara now does what it does for a guider that crashes: it stops the frame, brings guiding back, and takes the frame again.

### Fixed (run)
- **The frame count of a finished run includes its last frame** (#1134): the count was last read up to a second before the last frame was filed, so the summary of a run of three frames could say two.

### Added (tests)
- **Ara is tested against the real guider program** (#1134): `LiveGuiderContractTest` starts openastro-guider with a simulated guide camera, mount and main camera, and checks connecting, darks, calibration, guiding, dither, a changed exposure, and a guided run whose guider is killed, stopped or stays away. It skips unless `ARA_GUIDER_BIN` names the program; how to run it is in `docs/RUNNING.md`.
