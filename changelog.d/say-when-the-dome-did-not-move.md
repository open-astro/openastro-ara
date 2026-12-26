### Fixed (dome)
- **Ara says when the dome did not move** (#1860): after Open, Close, Park, Home or a turn, a dome that does not start to move within 3 s now gives "Couldn't move the dome", in Simple and in Standard, also when you closed the window in the meantime. Before, "Parking…" went away and nothing was said. A dome that already stands where you send it does not move either, so it gives the same message. The other dome buttons wait from the moment you press one. Stop works from that moment too: Ara sends it at once, also while the rig has not answered the move yet.
- **Standard shows a shutter fault** (#1860): the dome page now says "Shutter fault: open or close again.", as Simple did.

### Fixed (flat panel)
- **Ara says when the flat panel's cover did not move** (#1860): a cover that does not start to move within 3 s now gives "The flat panel didn't make that change", in Simple and in Standard. A cover that jams on its way gives the same message. Before, only the light was checked. You can still set the light while the cover moves.

### Fixed (rotator)
- **A rig that does not answer is named as the reason** (#1860): when the rig does not answer a rotator move, Ara now gives that reason. Before, it said only "Couldn't move the rotator" after 3 s, also when the rotator was turning.
- **No false "Couldn't move the rotator" on a slow connection** (#1860): Ara now takes a new reading before it says that the rotator did not move. Before, it could go by an older reading while the rotator was turning.
