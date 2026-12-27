### Fixed (polar align)

- **A mount that turns wrong turns once and no more** (#2067): the photo after each turn is now checked before the motor starts again. When the mount turned the other way on a start from here, turned far too little or too far, or moved its Dec axis, Polar Align stops there and says what happened. Before, a second turn ran first.
- **A start from here learns which way your mount turns** (#2067): after a turn the wrong way, start again and Ara turns it the right way. Close to the limits, Ara turns 5° first and looks.
- **A mount that stands still on its way Home is noticed in about 15 seconds** (#2067): Polar Align stops it and says so, where it used to wait for minutes.
