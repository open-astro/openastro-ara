### Fixed (equipment)
- **No more false "device degraded" warnings when the mount starts to move**: the bridge has no position for about a second at the start of a move, and Ara asks more often around a move, so three failed reads in that second counted as a fault (19 times in one night). A device now also has to fail for 3 seconds. A real outage is still reported on the third regular reading, about 4 seconds in.
- **A connect request that names no device gets a clear answer**: the daemon failed with an internal error (500); it now answers 400 and says what is missing, for every kind of device.

### Fixed (guiding)
- **Ara finds its guider profile again when the name has a special character**: a name like "Askar N160 · AM5N" is stored by the guider as "Askar N160 ? AM5N". Ara did not recognise it, tried to create it again at every connect and showed "profile name already exists". It now looks for the stored name, so copying, renaming and deleting such a profile also reaches its guider profile. If the guider still says that a profile exists, Ara selects it instead of going on with another one.

### Fixed (sequencer)
- **Hidden macOS files are no longer read as sequence templates**: macOS leaves `._name.json` files beside files it copies, and each one was logged as a broken template every time. Ara skips them and leaves them where they are; a template that is really broken is still logged.
