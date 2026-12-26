### Fixed
- **Ara says why it refused in your language, wherever you asked** (App, #1847): when the rig refused a rotator move, a GoTo from the mount panel or Run in Standard for a reason the app knows, the app still showed the rig's English sentence. It now uses its own words, in English and Brazilian Portuguese, for every call.
- **A full storage disk is no longer called a missing one** (Sequencer, Camera, #1847): the dialog in Standard said "No storage disk" when the disk was only full. Starting a plan or Take One on a full disk now says that it is full and how much space is left, in your language, and the dialog is translated too.

### Changed
- **More refusals carry a declared reason** (Server API, #1847): starting a plan, Take One, autofocus and "Skip this target" now say in `reason` that the storage disk is missing or full, that the Bahtinov readout is running, that the camera is busy or not connected, or that the plan is on no target. The old `title` words are still sent, so an older app keeps working with a newer rig, and a newer app with an older rig.
