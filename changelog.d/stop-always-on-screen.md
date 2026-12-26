### Changed

- **The words in the middle say what the shutter does in this mode** (client, Simple, #1911): before the first picture they always said "Tap the shutter to take a frame", also in Guider and Polar align, where that tap starts guiding or the alignment. Now each mode has its own: start Autofocus, start Polar align, start guiding, start the plan ("Pick a target first" without one), take the flats. In Focus and Calibration they follow what you picked there. While the mode's routine already runs, nothing is said (in Guider also while the Guiding step moves the mount, and its panel no longer says to tap the shutter then); nor in Preflight's Plan and Guide steps, where imaging and guiding start later by themselves. What the shutter does has not changed.

### Fixed

- **STOP stays on the screen when the picture is full** (client, Simple, #1775): on a phone or a tablet held upright, a tap on the picture hid STOP with the other controls, so an Emergency Stop took a tap first. Now STOP stays in its exact place, and a hold you have begun goes on while the controls come or go. Sideways STOP went out for a moment as the controls came back; it no longer fades with them. "Tap the picture for the controls" stands beside it, as it did sideways.
- **STOP has one place in every mode** (client, Simple, #1775): upright it moved up a little in Calibration, where the shutter has words under it.
- **The full picture's words no longer lie on each other** (client, Simple, #1775): sideways the Live Stack's line stood behind "Tap the picture for the controls", and at large text so did the card that offers a lost rig.
- **Start anyway starts the plan on a phone held upright** (client, Simple, #1776): with polar alignment not done tonight, **Start** on Plan's sheet asks first. Upright the question closed the sheet, and **Start anyway** then did nothing. It starts the plan now. The play button in the bar was not affected.
