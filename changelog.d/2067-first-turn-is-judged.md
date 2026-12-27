### Fixed (polar align)

- **A mount that turns wrong turns once and no more** (#2067): the photo after each turn is now checked before the motor starts again. When the mount turned the other way on a start from here, turned far too little or too far, or moved its Dec axis, Polar Align stops there and says what happened. Before, a second turn ran first.
- **A start from here learns which way your mount turns** (#2067): after a turn the wrong way, start again and Ara turns it the right way. Close to the limits, Ara turns 5° first and looks.
- **A turn that ran long no longer adds up** (#2067): on a start from here, Ara makes the turns after it shorter, so the scope ends where Ara checked that it is safe. From Home, Ara makes a turn shorter when turns that ran long would otherwise let it lift the counterweight above level. When there is no safe turn left, Ara stops and says so. An overrun of the last turn itself cannot be prevented.
- **Stop is final, also on a slow link** (#2067): the mount could still be sent Home when you pressed Stop or Emergency Stop just before Ara's own Find Home.
- **A mount that stands still on its way Home is noticed in about 15 seconds** (#2067): Polar Align stops it and says so, where it used to wait for minutes. Ara first asks the mount whether it is at Home, so a slow link does not turn an arrival into a fault.
