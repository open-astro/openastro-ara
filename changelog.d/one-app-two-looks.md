### Fixed (safety)
- **The full UI's safety alarm can always be silenced**: the alarm was a dialog that belonged to the main screen. When the link to the rig dropped for 15 seconds while it was up, the Silence button did nothing and the siren kept going. The alarm now lies over every page, the start screens included.
- **No siren for your own Emergency Stop in the full UI**: a stop you press on this device no longer sets off the alarm on it. Simple Mode already did this.
- **On Linux the sky map no longer covers the safety alarm.**
- **On Linux the Sky Map no longer covers Simple Mode's controls**: the sky lay over the whole window, with Emergency Stop, Switch look and the messages under it. It now keeps to the room between them, and gives way to a panel that opens over it. After Switch look it stayed empty; that works too.
- **Typing cannot silence the safety alarm any more**: the first space or Enter typed as the alarm came up silenced it, before it made a sound. Now Tab goes to Silence first, then space or Enter presses it.
- **No key reaches the page under the safety alarm**: with the app opened while the alarm was up, the page under it took the keyboard, so its keys worked out of sight, the one that stops the plan too.
- **An arrow key no longer picks a button on the safety alarm**: an arrow and Enter meant for the page silenced it or sent the stop. Only Tab reaches its buttons now.
- **The full UI's mount arrows stop by themselves**: when the Wi-Fi or the app drops while you hold an arrow, the mount now stops after about a second instead of moving on. The arrows also stop when you leave the app or the page, and they are off while a plan runs, while guiding and during polar alignment, with the reason under them. Stop always works, and says so when it did not reach the mount. Simple Mode's arrows already did this; both now use the same code.
- **Emergency Stop and Stop Mount end a held mount arrow**, in both looks: with an arrow still held, the next signal from the app started the motor again. The rig now refuses it too, so a stop from another device holds. Press the arrow again to move on.
- **A safety alarm ends a mount move by hand**, in both looks. In Simple Mode the mount kept moving after you let go of an arrow key when the alarm, or anything else, had taken the keyboard meanwhile.
- **The mount arrows know of a plan that is not the one you have open**: in both looks they are off while any plan runs on the rig.
- **After a lost connection Ara asks the rig again what runs**: an open Mount page could go on with the old answer, so the arrows and Park moved the mount in a plan that started meanwhile. While the rig has not said, the arrows are off with "Checking for a running plan". Stop always works.

### Added (safety)
- **Emergency Stop on the safety alarm**: hold it for 2 seconds without silencing the alarm first. Until now only Simple Mode on a phone had it. The alarm then closes, so you can read what the stop did. Conditions that turn safe while you hold it no longer take the button away.
- **Emergency Stop on every page**: the Image Library, Stats, Sky Album, Calibration, the set-up wizard, the profiles page and the full settings pages covered the button, so you had to go back first. It is now at the bottom of each of them, in both looks. A message in the full UI no longer comes up over it, and on a phone the open Settings menu leaves it free.

### Fixed (meridian stop)
- **The full UI now says why the mount stopped at the meridian**: with the meridian flip off, the rig stops tracking before the meridian. Only Simple Mode told you, and only if it was open at that moment. The rig now also puts a notice in the list behind the bell, as it does for the clearance limit.

### Added (warnings in Simple Mode)
- **Simple Mode now tells you what the rig warns about**: "Camera lost", "Guiding lost, sequence paused", "Mount NOT parked" and the like were only behind the bell in the full UI. They are now messages in Simple Mode, amber or red, over any page, and they stay until you close them. Closing one marks it read on every device.
- Nothing is told twice: "Camera recovered" takes "Camera lost" away, and a warning Simple Mode already showed (dew, a filter to swap, the meridian stop) does not come again. More than three at once become one message that names the worst.
- **A device that comes back does not hide what it cost the night**: "Sequence aborted, mount NOT parked" is a message of its own and stays until you close it. When the device is back but the plan is still paused, the message says so.

### Added (list of notices in Simple Mode)
- **A bell in Simple Mode**, on phones too: it shows how many notices are unread and opens the same list the full UI has. At its foot, Diagnostics and Faults say what is wrong right now.
- **Review on the morning message**: it names the worst things that happened in the night, and Review opens the list. Until now it had only OK.
- **The morning message no longer leaves out the worst**: it lists six notices and took the newest six, so a critical one from early in the night could be missing. The worst stay now, and what does not fit shows as a message of its own.

### Fixed (list of notices)
- **A notice can be removed from the list on a phone or tablet**: the × showed only under a mouse.
- On a small phone, or one held sideways, the two rows about devices and faults scroll with the list. Opened, they left no room for the notices.
- The list is now in Portuguese too, with the Diagnostics and Faults rows under it. The rig's own sentences are still in English.

### Changed (warnings from the rig)
- **New notices show at once** in both looks. The app used to look for them once a minute. With an older rig it still does.
- "Guider reconnected automatically" is now a plain notice, not a critical one. It no longer goes to your phone as a push alert; it is in the list behind the bell.

### Fixed (gear during a plan)
- **The full UI's rotator has a Stop button.** Until now only Simple Mode could halt it while it turned.
- **The question before the rotator or the filter wheel moves now knows every plan on the rig**: it looked only at the sequence you had open, so a move went out at once while another one ran. If the rig cannot say whether a plan runs, Ara asks.
- **The filter list in Settings asks before it changes the filter while a plan runs**, as the filter picker on the Live tab and Simple Mode do. It also says so when the wheel never starts to move; it used to go quiet.
- **The full UI asks before it moves the dome while a plan runs** (shutter, park, home, slew). Stop never asks. Simple Mode now also asks when the running plan is not the one you have open.
- **The full UI asks before the flat panel changes while a plan runs** (cover, light, brightness), so a stray tap does not put its light in a frame.
- **The full UI asks before it parks or homes the mount while a plan runs**, from Settings and from search. Simple Mode now also asks when the running plan is not the one you have open.

### Fixed (unsaved changes)
- **Settings keeps what you typed**: a page read the rig's copy again each time it opened, so a change you had not saved yet was gone when you came back to the page. Planning and the first start of Simple Mode dropped such changes too.
- **A value you are still typing in Settings counts**, on a phone and a tablet too. Back, another page or another tab used to drop it or leave it without the question, and Save could send the old value.
- **Simple Mode asks before All settings closes on unsaved changes**, and one of its own rows no longer saves such a change along with its own.
- **The Sequence tab keeps unsaved changes** after a visit to Simple Mode or a lost connection. It used to load the saved copy over them, undo history included.
- **The full UI asks before unsaved changes are lost**: when you switch to Simple Mode, go back to the launchpad, open another sequence or make another profile active. Discard or keep editing.
- Pushing the offline draft you have open sends your unsaved changes too.
- **A new plan uses the saved settings.** A value typed on a settings page and not saved yet stays on that page; a plan, flats or darks made meanwhile no longer take it.

### Changed (one app, two looks)
- **Switch between Simple Mode and the full UI with one button**, in the same spot in both: between Night mode and Settings, on computers and tablets. It is no longer an Experimental setting. Search finds it too ("switch look").
- **It asks first** when the switch would stop a polar alignment that Preflight started, or when a Bahtinov mask may still be on the telescope. A plan, guiding and a focus run carry on.
- A new install on a computer still opens in the full UI, a phone always shows Simple Mode, and your computer keeps the look it showed before the update.
- The Experimental page in Settings is gone. Its other switch, Permanent pier, is under Location & sky, where it already was.

### Added (all settings in Simple Mode)
- **All settings, at the bottom of Simple Mode's Settings**: one link to every settings page the full UI has, on phones too. *When to stop* and *Notifications* are at the top of the list. Alarm sound, phone alerts, what Ara does in bad weather, site details, plate solving, filter names, file names, backup, the server log and a server restart were only in the full UI until now. Search finds it as well. The search on those pages opens Simple Mode's own Image Library, Sky Album, Stats, Monitor and Calibration, and only *Switch look* leaves Simple Mode. The rows are tall enough for a finger, and a page that waits for the rig fits a small phone held sideways.
- **The settings pages fit a phone**: the list first, then the page you pick, and Back returns to the list. Fields stand under their names and buttons wrap. Before, a page could run 260 px off the screen.
- **Change beside the clearance limit** in Simple Mode's Mount window opens the page with that limit and shows you the row. Until now the window only showed the value.

### Added (phones held upright)
- **Every part of Simple Mode has a button on a phone held upright**: Calibration, Preflight, Stats and Sky Album are now in the row of words above the shutter. Until now you had to turn the phone or search for them. Swipe the row; the word of the part you are in comes into view. Monitor and Best moved to the end of it.

### Changed (order of the modes)
- The mode grid and search in Simple Mode now list the modes in the order of the right rail: Plan before Calibration, Preflight last.

### Fixed (the list of the night in Simple Mode)
- **The list of the night comes back** after the app restarts and on a second phone, tablet or computer, started or not. It was on the rig all along, but only the device that made it showed it. Targets, filters, frames, gain, flats and framing are all there, and you can go on editing it.
- A list that another device started or changed shows as it is now. One that has ended, or whose night is over, does not come back.
- A target you are editing stays the one you edit when another device changes the list. If it is taken off the list, the edit closes and says so.
- A start time you had set comes back with the list while it is still ahead. Once it has passed, Start begins at once: the old wait is taken out, where the rig would have waited until that hour the next evening.
- Simple Mode no longer shows the list of one rig after you connect to another.

### Added (skip a target, and what to do after a mount stop)
- **Skip this target** in Simple Mode: in the plan's panel while a target is imaged. It asks first, keeps the frames taken and goes on with the next target, or ends the plan after the last one.
- The full UI's Sequence tab has **Skip this target** too while one is in hand. It asks first as well. **Skip** beside it still ends only the step in hand. On a rig whose software is older, Ara says to update the rig and the run stays as it is.
- After a mount stop, Simple Mode's plan panel has **Verify position**: one picture, solved, that shows where the mount points. Nothing moves. Skip this target and Stop plan… are there too.

### Fixed (Resume while another step runs)

- A step that fails, or that asks for you, while Resume centers the target again now keeps the plan paused and says why. The plan used to go on over it. After a failure, the unattended shutdown starts its countdown too.

### Fixed (skipping a target)
- **Skip this target** in the full UI's *Mount stopped* window skips the target. Before, it skipped one frame and the plan went on with the same target.
- **Skip target**, as the choice for when guiding is lost, does the same. Before, the plan took the next frame of the same target without guiding. The flats and the Calibration block at the end of the night are left alone: they need no guiding.
- **Skip this target after a failed meridian flip** goes on with the next target. The flip leaves the mount parked, and every later target failed on that. Ara now unparks it first, if the flip itself parked it and the weather is safe. Otherwise the run keeps waiting and says why.
- Simple Mode's progress and Monitor count each target's own frames after one ended early. Before, the next target's frames were counted to the one before it.

### Fixed (buttons in Simple Mode that led to the wrong place)
- In the Image Library, **Capture Calibration Frames** opens Simple Mode's Calibration on the night you picked, and **Resume Target** opens Plan with that target. Both used to send you to a tab that Simple Mode does not have. Nothing is queued or moved until you start it.
- **Open optics**, after a position check that needs the telescope's numbers, opens them on Simple Mode's own Rig page.

### Added (Simple Mode's Devices list)
- **Cancel** on a device that is still connecting, for a connect that hangs.
- **⋯** on each device opens **Connect at start** (On or Off: whether the rig connects it by itself when it starts) and, for a device that is not connected, **Remove this device**, which asks first.
- **Choose…** on the guider opens its settings page, where the guide camera and the guide mount are picked.
- The buttons of a device are under its name, so the name has room.

### Added (Simple Mode guiding)
- **Guiding** On or Off for a target on the plan sheet, on a rig with a guider. A target left off says **not guided** in the list. It also holds for a list made by day, before the guider is connected. A Stop Guiding step no longer counts as failed when there is no guider to stop.
- **Pick the guide star with a tap**: with Preview on the guide camera and its loop running, a tap on a star picks it to guide on, and a tap on the picked star clears it. A line under the picture says so.
- **Advanced guider settings…** in the guider's window opens every guider setting, the same list as in the full UI.

### Fixed (start at dark)
- **A start at dark or at a set time no longer waits a whole day.** Picked less than 15 minutes ahead, the plan got a wait for a time that had already passed, and the rig held the run until that time the next evening. Such a wait is now left out: the camera starts to cool at once.

### Added (start and end of a run in the full UI)
- **Run asks when to start**: now, at dark or at a time you pick, as Simple Mode does. The rig waits by itself, so the app can be closed, and a cooled camera starts to cool 15 minutes before. A start time the sequence already has comes chosen. When the run starts now instead, the window says that the old wait goes.
- **Stop at dawn is on by default.** A run from the full UI went on taking light frames after dawn unless you had built the stop into the sequence. Steps after the targets, such as the warm-up or flats, still run. A dawn stop you made yourself stays as it is.
- **Park the mount at the end** is a tick box that starts off: Ara does not move the mount unless you ask. A sequence that already parks shows it ticked.
- The choices are saved as steps of the sequence, so the tree shows what will run.
- **Run starts the copy on the rig**, with what another device added to it. With unsaved changes here and a newer copy there, it asks which version to keep before it starts anything.

### Added (warnings in the full UI)
- **The full UI now tells you on any tab when the rig needs you**: a run that waits for you, a camera cooler that does not respond, a device that failed, dew, and a guider that could not calibrate. Until now only Simple Mode said so; the full UI had it on one tab or behind the bell. It is one window with the buttons that help, such as Resume and Reconnect, and it goes by itself when the trouble is over.
- **Both looks also tell you of a waiting run that is not the plan you have open.**

### Added (Monitor, Sky Album and language in the full UI)
- **Monitor and Sky Album are in the full UI's bottom bar**, and search finds them. They are the pages Simple Mode has. Hold a tile of Monitor to open the tab or the settings page it belongs to. A card's "Image this" asks for the plan and adds the object to the sequence.
- **Pick the app's language in Settings → Language / Idioma** in the full UI. It was only in Simple Mode. Much of the full UI is still in English only.
- **Monitor's charts fill from when you open Ara, in either look.** They stopped while the full UI showed, and while a page such as the Image Library was open over Simple Mode.
- In the full UI, Monitor fits a small laptop window (1280 by 668) without scrolling.
- **Monitor follows the run on the rig**, also when another sequence is open in the editor.

### Added (Live Stack in the full UI)
- **Live Stack is on the Live tab**: the lights of the night added up into one picture that gets cleaner with every frame, with on and off, Reset, and Last light for the single frames. It was only in Simple Mode.

### Added (safety in the full UI)
- **The Safety Monitor page says why the rig is unsafe and since when**: the monitor, and each weather reading past its limit. It also reads Unsafe while only the weather is past its limits. Before, it showed the monitor's word alone.

### Added (pointing in the full UI)
- **Check where the telescope points, on the mount's page.** Check takes a fresh photo and says how far off the mount is. Center and Sync act on the answer. Before, the full UI could only solve the frame already on screen.

### Changed (starts that wait for the main camera)
- **Guide and Polar Align's Start wait while the main camera takes frames**, in the full UI as in Simple Mode, and say why. Both can turn the mount and would spoil the frame. Stop never waits.

### Fixed (planning)
- **The first target you planned could fail with "Couldn't create the run"** when no page had read the imaging settings yet. Ara now waits for them.

### Added (planning in Simple Mode)
- **Plan a target from its coordinates in Simple Mode.** The pin button in the plan sheet's search box takes a typed or pasted RA and Dec, in J2000 or JNow, with a name. Typing a position into any search opens the same form. A target you typed stays where you typed it, even when its name is also an object's, and it keeps that place in Recent. The form now reads in Portuguese too.
- **The plan sheet shows how a target is framed.** It gives the camera angle and says when the box is off center, and **Clear framing** goes back to the target in the middle. The list of the night shows the angle too, and a queued target's framing can be cleared when you edit it.
- **Turn the camera by hand with a live angle, in Simple Mode.** On a rig without a rotator, **Rotate camera** on the plan sheet shows how many degrees are left to turn. Closing it stops the frames, and so does Switch look from either look. This readout is now in Portuguese in both looks.

### Fixed (planning in Simple Mode)
- **A name that only Simbad knows can now be planned.** Simple Mode's sky went to it but offered nothing to press.

### Added (test frames in Simple Mode)
- **Offset and binning of a test frame.** One row in Preview's settings shows both and opens them. A camera that has neither has no row.

### Added (focus pictures in Simple Mode)
- **Pick the star for the Bahtinov mask yourself.** While Manual focus takes frames, a tap on the picture picks the star to measure, as in the full UI, and the fitted spikes are drawn on it. **Whole frame** goes back.
- **Zoom the focus picture.** Pinch or turn the mouse wheel on any focus picture, beside the open readout too. The mask's panel also has 1×, 2× and 4×.

### Changed (one list of tonight's best targets)
- **The sky map opens on more sky and less ground**, in both looks: the ground takes the bottom third of the screen, where it took half. "Tap the shutter to take a frame" no longer lies across the stars of an open Sky Map.
- **Tonight's Sky in the full UI and Tonight's Best in Simple Mode are now the same list**, in the same order. They used two rankings and could disagree about the same night.
- **The ranking is the 0–100 score, for what is left of the night**: it counts the hours above 30° from now to dawn, and a target about to set falls back. Simple Mode put the hours first, so in winter its list was full of tiny galaxies near the pole, with the Rosette and the Flaming Star left out. That order is still there as **Most hours**.
- "Other" objects with no size and no brightness no longer crowd the list.
- **Sort and filter in the full UI**: by best, most hours, transit or altitude now, and by type, peak altitude, imaging hours and what fits your field. Until now it had only Up now.
- **Why? in Simple Mode**: each target says why it is suggested, which filters suit it, how many hours it needs and the best sub length. The **sub calculator** is there too, beside Refresh.
- **Up now switches itself on after dark in both looks**, until you choose yourself. Your choice is kept on the device. With nothing up, the list says when the next target opens.

### Added (come back to where you were)
- **Switch look opens the matching place in the other look**: Plan and Sequence, Focus and Smart Focus, Polar align, Calibration, the Sky Map and Planning, a device's window and its page. Switching back brings you to where you left. Until now every switch went back to the start.
- **After a restart the app opens where you left it**, in either look and on a phone. It only chooses what you see: nothing is started and nothing moves. On Linux, Simple Mode starts without the Sky Map.
- **The search and Settings keys do the same in both looks**: ⌘K (Ctrl+K) opens search and closes it, ⌘, (Ctrl+,) opens Settings.

### Added (the last extras, in both looks)
- **Simple Mode has links to Help and to Before you sleep**, the check of the whole rig before you go to bed, in Settings › Rig under Logs & bug report. On a phone too.
- **The full UI shows each device's driver, SDK, firmware and serial number** at the end of its Settings page, as far as the rig can tell.
- **The full UI draws the last frame's histogram as a curve** above the numbers on Live.
- **The full UI can shoot bias again when some are on file**: tick Bias in the flats window. The box used to be off. The server has to be updated too.

### Changed (the Sky Map in Simple Mode)
- **Simple Mode's Sky Map is now the same sky as the full UI's.** It drew a dark chart of its own (#1647) with a grid that circles the celestial pole, so the sky looked tilted. Now it has the level grid, the Milky Way, brighter stars and, once you zoom in, real sky photographs. The names of the constellations are gone with the old chart: the full UI does not show them.
- **It follows the layers and catalog rings you picked in the full UI**, when it opens and when you change them on another device. Simple Mode still has no buttons for them, so a ring is switched off in the full UI.
- **Framing** on the Sky Map has a darker background, so it reads over a bright photograph. It also says when photographs are missing for want of internet, as the full UI does.

### Fixed (sky photographs without internet)
- **A search or a target no longer waits for sky photographs that cannot load**, in both looks. At a dark site the map could stop answering for about five seconds.
