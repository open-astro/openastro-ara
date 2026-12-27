### Fixed (plans)
- **A filter change that did not happen fails its step** (filter wheel, #1185): when the wheel went away at the wrong moment, or never told its filters, the plan counted the change as done and took the next frames through the wrong filter. The step now fails and says why. The same holds for a manual filter wheel.
- **Other gear that did not move is no longer counted as done** (focuser, rotator, dome, mount, camera, #1185): a move of a focuser or a rotator that is not connected, or that never told where it is, is refused instead of made from a position of 0. The steps for the dome's direction, the dome that follows the mount, the mount's home and the camera's warm-up fail when the gear did not do it, and say when it is not connected.
- **Loop While Safe and Loop While Unsafe of a NINA plan run** (sequencer, #1185): Ara did not know them, and left out the whole block without a word. They now follow your safety monitor, as in NINA. A monitor that is not connected, or cannot be read, is not safe. If the software of your rig is too old for these loops, the import says so.
- **The import names a block that will not run** (sequencer, #1185): a block with a loop condition that Ara does not know does not run at all. The import said only that the condition is skipped. It now names the block, and the import's warnings are in the app's language.

### Fixed (filter wheel)
- **The question to swap a filter by hand comes back** (#1185): after **Later**, nothing asked again when the plan, or you, wanted the same filter once more, and the plan stood still. The question now comes back on every screen.
- **An answer that was not sent says so** (Standard, #1185): the answer to a hand swap on the filter wheel page did nothing, without a word, while the app was busy with the wheel. It now says that the wheel is busy.

### Fixed (guiding)
- **The calibration stays while the Guiding step runs** (#1185): **Clear calibration** in Standard, or an older app, could take the guider's calibration away under the step. The rig now refuses it, and the button is off and says why.
- **"Guider connection lost" goes away when you connect the guider** (#1185): while Ara still tried to bring the guider back, a connect by hand left the notice "Attempting to recover it" in place. Ara now says that it is connected to the guider again.
- **Guide and Stop guiding are in your language** (Standard, #1185): the button on the guiding strip, and the words when it fails, were always English.

### Fixed (end of the night)
- **A restart does not promise to warm the camera** (#1185): the shutdown window said that the camera warms up, which can take 30 minutes. That is only so for a shutdown. The window and the user guide now say it.
