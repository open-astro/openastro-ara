### Fixed (storage)
- **The copy window no longer calls the server's internal disk safe to unplug**: it said so when the disk list was still being read as the copy ended.
- **The wear reminder shows only once Ara knows which disk is in use**: for a moment it stood over a USB disk. A disk that is not plugged in is now "Unknown disk", not "Internal storage", in Simple and in Standard.

### Fixed (Simple Mode)
- **An upright phone shows a success message over an open page** such as Settings, for example that a disk is ejected. Before, nobody saw it.
- **A plan whose target is still down says so in the middle of the screen**, with the time from which you can start it.
- **Very small phones with very large text**: the buttons of Plan no longer stand over the bar at the foot, and the guiding row keeps its words inside its card.
- **Many messages over the full picture leave the card of a lost rig free**: Reconnect and Add by address can be pressed; the messages scroll above it.

### Fixed (Live tab)
- **The exposure timer no longer shows too much time left after a lost link**: it goes by the camera's own progress, and shows only the length of the exposure until the camera says how far it is.
- **Live View says why the rig refused it**, in place of "server returned 409".

### Fixed (Sequence tab and Monitor)
- **An app that starts in Standard knows the targets and frames of a running plan made in Simple**: before, it read that plan only when Simple was open. A plan made in Standard is as before.
- **Monitor counts down only the plan's own frames**: a picture to centre on or to focus with no longer looks like one.
- **A plan change the rig refuses during a run says why in your language** when Ara knows the reason, and what to check when the rig did not answer.
- **Undo is readable after you delete a step**: its text was too pale on the light message.

### Fixed (focus)
- **The locked exposure picker shows which time runs** during the Bahtinov readout and the live focus of the guide camera.
