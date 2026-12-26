### Fixed
- **Ara says in your language why it refused a filter or a camera** (Equipment, #1847): when the rig refused a filter change, the answer to a hand swap ("is in", "Cancel swap"), or the guide camera as the main camera, the app showed the rig's English sentence. It now uses its own words, in English and Brazilian Portuguese, and says what to do next.

### Changed
- **More refusals carry a declared reason** (Server API, #1847): the filter wheel commands, the camera connect, the cancel of an autofocus, and the cancel, save and discard of a focus offset calibration now say in `reason` why the rig refused. The `title` of these answers is now a readable title and no longer a code word. An older app shows the rig's English sentence, as before.
