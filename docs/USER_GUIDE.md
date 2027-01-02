# OpenAstro Ara — User Guide (v0.0.1)

Ara is two programs: a **daemon** that runs at the telescope all night (Raspberry Pi is the
reference platform) and the **OpenAstro Ara app** you plan and monitor from (Windows, iOS, Linux,
macOS, Android). The daemon owns the session — close the laptop, imaging keeps going.

Installation is covered elsewhere: [`DEPLOY.md`](DEPLOY.md) for putting a release on a Pi,
[`RUNNING.md`](RUNNING.md) for building from source. This guide starts at "both are installed."

Throughout the app, **⌘K / Ctrl-K** searches every setting by keyword, and the **?** affordances open
contextual help — when this guide says "find the X setting," search is the fast way there.

### Two looks

Ara is one app with two looks over the same rig: **Simple Mode**, with big buttons around the
picture, and **Standard**, with every option in view. On a computer or tablet the **Switch look**
button changes between them, at the same spot in both: between Night mode and Settings. Search finds
it too. A plan, guiding and a focus run carry on; Ara asks first when the switch would end
something, such as a polar alignment or unsaved changes. A phone always shows Simple Mode.
Not every feature is in both looks yet.

Simple Mode's Settings hold what most nights need. For the rest, press **All settings** at the
bottom of them, on a phone too. It opens every settings page of Standard, with *When to stop* and
*Notifications* at the top of the list. On a phone you see the list first, then the page you pick;
Back returns to the list. The search there opens Simple Mode's own pages too, such as the Image
Library; only *Switch look* leaves Simple Mode. Where this guide says **Settings ›** or **Settings →**, look there.

Simple Mode looks the same on a phone, a tablet and a computer. Five controls are always in the same
order: the menu, **Sky Map**, the round shutter, the settings of what you are doing, and **STOP**.

- On a phone or tablet held **upright** they are a bar at the bottom, and everything you open is a sheet
  on that bar. Your devices are behind the **Gear** button at the top.
- Held **sideways**, and always on a computer, they are a bar down the right, and everything opens
  beside it. Every device has its own icon along the top.

The menu button shows where you are. It opens every part of Simple Mode at once: Preview, Focus, Polar
align, Guider, Plan, Calibration and Preflight, then the pages Library, Stats, Sky Album, Monitor and
Best, and **Info**, which shows the facts of the last frame. A green tick means done tonight, a green dot
means running now.

To close something, press its ✕, tap the picture, or press **Escape** on a keyboard. With a keyboard,
**1** to **6** and the arrow keys change the mode too, but not while Settings, a list or a window is
open.

Simple Mode's list of targets for the night is kept on the rig. Close the app or pick up another
phone or tablet: the list is there when Simple Mode opens, started or not. A list nobody started is
gone after dawn.

The plan sheet shows when the plan starts: **Now**, **Dark** or a **Time** that you pick. The shutter,
the sheet's Start button and Preflight all start the plan for that hour, and the rig then waits for it.
**Add to queue** saves the hour with the list. An hour that you pick after that is saved when you add
another target or start the plan. An hour that has passed starts the plan now, until that night is over:
the next day the plan starts at dark again. **Now** is not saved: after you restart the app, the plan
has the hour of the last Add to queue again. If you picked Now before that Add to queue, the plan starts
at dark, or now if it is dark already. If the rig has not given its site, the app does not know
when it gets dark: the plan sheet says so, and you pick Now or a time. A list with only calibration
frames does not wait for dark. The list and its hour are for this night. For an hour of the next evening,
pick it and press Start on the same evening, not only Add to queue: the rig then waits for that hour.
With **Plan my night** the plan starts when its first target does. Inside the hours that you give, that is
now. When those hours are over for tonight, the form says that the window is tomorrow. Before you start,
the shutter's hint names the hour, and says **tomorrow** when the plan waits past this night. A plan that
starts in the dark or in the dusk before it stops at dawn. One that starts before sunset, or in the first
minutes after it, does not stop at dawn: for a whole night, start at dark.

With a Bahtinov mask (**Focus › Focus by hand** in Simple Mode), a tap on the picture picks the star to
measure; **Whole frame** in the panel goes back to the whole picture. Pinch or turn the mouse wheel to zoom
any focus picture, or use the panel's 1×, 2× and 4× for the mask's.

A test frame's offset and binning are in Simple Mode's **Preview** settings, in the row *Offset and
binning* (Standard has them on the **Live** tab). They are for single frames and for the loop's binning;
a plan keeps its own.

To choose the guide star yourself in Simple Mode, put **Preview** on the guide camera and start its
loop: a tap on a star picks it, a tap on the picked star clears it. **Advanced guider settings…** in
the guider's window opens the full list of guider settings.

On a rig with a guider, **Guiding** on Simple Mode's plan sheet takes guiding off for that one
target: the guider is stopped before the mount goes there, and the next target guides again. Keep
the exposures short without guiding.

Simple Mode's **Settings › Devices** connects, disconnects and chooses each device. While one is
connecting, **Cancel** stops it. **⋯** has **Connect at start** and, for a device that is not
connected, **Remove this device**. **Choose…** on the guider opens the page where the guide camera
is picked: pick it there, then press **Apply to guider**.

**Skip this target** leaves the target being imaged and goes on with the next one: a cloud, a tree,
enough frames. It asks first. In Simple Mode it is in the plan's panel; in Standard it is on
the Sequence tab while a target is in hand; **Skip** beside it ends only the step in hand, such as
one frame. The frames taken are kept; the skipped target gets no flats of its own. After you stop the
mount during a plan, the same panel has **Verify position** (one picture, solved; nothing moves),
**Skip this target** and **Stop plan…**. Skipping then sends the mount to the next target. After a
failed meridian flip that had parked the mount, Ara unparks it for the next target, unless the weather
is unsafe or somebody parked it since: then the run keeps waiting and says why.

The app's language is picked in **Settings → Language / Idioma** (Simple Mode: Settings → Rig). It holds until
you close Ara. Much of Standard is still in English only.

---

## 1. First contact

1. Start the daemon (it listens on port `5555` and announces itself on the LAN via mDNS).
2. Open the app. On first run it scans for daemons; pick yours (or add it by hostname/IP if your
   network blocks mDNS).
   **From another network, through Tailscale:** with Tailscale on both this device and the rig (**Settings,
   Remote access** sets up the rig), type the
   rig's full Tailscale name (it ends in `.ts.net`) and press **Use**. Tick **Remember this Tailscale name
   on this device** before **Continue**, and the rig is listed on this screen from then on. Ara does not connect
   to it by itself: tap it. The bin beside it forgets the name. If a different rig answers at a remembered
   name, the screen says so.
3. The app claims the **control slot**: one client drives the daemon at a time. A second client that
   connects can request a takeover — you'll get an Allow/Keep-connected prompt on the current one.
   Everything is LAN-only in v0.0.1 (no TLS/auth) — treat the network as trusted, or VPN into it.

## 2. The setup wizard

First run walks you through profile creation in five short screens: the profile's name and your site,
the connection to AlpacaBridge, your equipment, guiding, and a review that saves. Notes:

- **Skip** takes the defaults of a screen; you can change them later in Settings. It is off while the
  screen has something to fix, such as AlpacaBridge not found.
- The **sky catalogs** (stars + deep-sky objects) ship inside the rig server package, so the
  planetarium, search and Tonight's Sky work offline from the first start. The **plate-solver star
  database** is the one download: the review screen works out the field of view of your camera
  (and of the guide camera, which polar alignment solves) from the focal length, the reducer or
  Barlow factor you enter on the equipment step, and the sensor the camera reports, then lists the
  ASTAP database each needs — the smallest that covers the field (D05, 109 MB, for most refractors
  and lenses; G05/W08 for wide lenses and all-sky cameras; D50/D80 for narrow fields) — and downloads
  it on the rig after Save. The rig needs internet once. A field narrower than about 0.15° cannot be
  solved by any database; the screen says so. Settings → Sky data marks the main camera's pick as
  Recommended and lists every database installed; nothing is removed when a second profile needs a
  different one.
- The wizard writes a **profile**; you can create more later (Settings → Profile) and export/import
  them. Exported profiles are stripped of paths, secrets, and location — the recipient re-runs the
  wizard sections that need local values. Each profile has a matching **OpenAstro Guider profile**
  (same name) holding its guide calibration and dark library. Deleting a profile asks whether to
  delete that guider profile too (on by default; off when another profile of the same name shares
  it). The guider keeps a letter like "é" as "?", so "Rig é" and "Rig ü" share one guider profile:
  give your profiles names that differ in plain letters or numbers. The guider profile goes right away when the guider is connected and idle; with no guider
  connected, or while it is guiding or calibrating, the delete waits and runs the next time the
  guider connects or stops — the dialog says which, and a message after Delete reports what
  happened.

## 3. Connecting equipment

The top bar shows a button per device (Camera, Mount, Guider, Focuser, Filter Wheel, Rotator, …),
with a status dot that blinks green while the device is working. Tap one to open its Settings page,
where you connect/disconnect it and use its controls. Everything speaks **ASCOM Alpaca**;
devices are discovered on the LAN. **Auto-connect on boot** is on by default for every device: when Ara
starts on the rig it connects each device that was connected before, and the guider at the address in
your profile. Some devices can move after that. The filter wheel goes to slot 0 on its first connect, unless **Park on
slot 0 on first connect** is off. A dome gets no shutter command, but if **Follow the mount** is on, Ara
can then turn the dome. The mount gets your site and the time; the connect does not move it or turn tracking on.
If the safety monitor reads unsafe when it connects, Ara acts at once as set under **On unsafe**, also
with no plan: by default it parks the mount, then closes a connected dome. A weather station does this
only while **Weather triggers safety** is on.
Turn auto-connect off on the page of a device that you want to connect by hand.

A device that does not answer yet when the rig's computer starts has a blue ring and reads **Waiting
for the mount** (or whatever it is): a mount often joins the rig's Wi-Fi a minute or two late. Ara
keeps trying and connects it by itself. **Connect** tries it now, and **Stop waiting** ends the wait;
in Simple Mode that is under **⋯** in **Settings › Devices**.

- **Camera** — cooler on/off with a target set-point ("Cooling to −10.0 °C" shows next to the live
  sensor temperature), gain/offset/binning capabilities, readout-mode picker where the driver
  offers modes. Connecting a camera auto-fills your profile's optics geometry for framing.
  If the cooler stops by itself, Ara switches it on again at the same set-point (after the exposure,
  when one is running), and the plan's next light or dark waits until the sensor is cold again. A
  meridian flip that comes due during that wait runs first, and a target that sets meanwhile ends. A
  frame that ended with a warm sensor is tagged "warm sensor". If the cooler does not come back within
  a minute, Ara warns you and pauses the plan; **Resume** tries again and waits for the cold sensor. On
  a night too warm for the set-point, with the cooler at full power, the plan goes on. To go on without
  cooling, switch the cooler off first.
- **Mount** — slew/park/tracking controls plus a big Stop. Ara's meridian-flip handling is on the
  Sequencer side (see §7). **Pointing → Check** takes a short photo, solves it and says how far the
  telescope is from where the last GoTo aimed. It moves nothing. **Center** then slews and solves
  until the target is in the middle. Guiding that was on stops first, and starts again when the target is centered; after a
  Center that failed, or that you stopped, start it yourself. **Sync** tells the mount where it points. Sync shows only
  while no plan runs, the guider does not guide and the mount is still; moving the mount drops the
  answer. Simple Mode has the same under Settings → Mount.
- **Guider** — Ara drives a separate guiding daemon (openastro-guider, a PHD2 fork) over its own
  port. The top-bar Guider button opens its Settings page: connect it from the connection card
  there, and the page's Calibration section builds its **dark library / defect
  map** and can also **delete** either artifact (with confirmation). The daemon's own equipment (guide
  camera, mount, rotator, Alpaca server) is configured entirely under **Guider equipment** on that
  page: refresh the daemon's device choices, discover Alpaca servers on its network, pick
  devices, and **Apply to guider** — no visit to the daemon's web portal is ever needed. If you
  change the guide camera, Ara flags the existing dark library as stale and recommends a rebuild.
- **Guide darks** — the guide camera's dark library is the same build everywhere: in the Checklist's
  Guiding step, Rig setup, the setup wizard, Simple's Calibration page and the Guider's Settings page. Build it
  once and every page knows it. **Build again** takes them anew at any time. Press **Build guide darks**: Ara asks for the cap on the guide scope
  (or closes a cover that it can close, and leaves it as it was after), checks that no light gets in, and takes darks for the
  exposures and the binning that it guides with. **Change** picks another shortest or longest exposure,
  or 1×1, 2×2 or both, and the time follows your choice. Ara then guides only with what the darks
  cover. If a dark build that you started in the guider itself still runs, Ara ends that build first. **Stop** keeps the darks that you had; an older guider first finishes the frames of its current
  exposure. If the link to the guider drops during a build, the guider ends that build by itself. Where
  Ara can keep a copy of the darks that you had, it puts them back when the guider and its camera are connected again
  and nothing uses the guide camera. With the packages Ara cannot keep a copy, because the guider runs
  as another user: it then says that the darks from before may be gone, and asks for a build when they
  no longer match. When Ara asks for new darks it says why: another camera, gain, temperature, binning or
  exposure, or darks older than 90 days. For darks that Ara did not build, it cannot know the gain and
  the temperature, so it asks for a build. Where the guider keeps darks for one binning at a time, you
  choose one. No plan and no guiding starts during a build.
- **Dome / flat panel / switches / safety monitor / observing conditions** — each has a panel with
  the controls its capabilities report.

The **Safety Monitor** page says why the rig is unsafe: the monitor itself (which never tells a
reason) and every weather reading past the limit you set, when weather may trigger safety. It also
says since when the monitor reads unsafe. Wind past its limit makes the rig unsafe even while the
monitor reads Safe.

Ara shows a device's state only while the device answers. When it misses four reads in a row, or the
app loses its link to the rig, its page says so in place of an old "Safe" or "Moving…". Fewer missed
reads change nothing. When the link comes back, or when you come back to an app that was out of sight, each
device is old until it has answered again: its window says "Reading…", its dot is blue, and Standard's page
shows a turning wheel. A device that moved keeps its **Stop** there, and the mount keeps its **Park** until it has answered.
A device's page stays where you scrolled to, and what you typed in a field is still there when you come back to the
app. A window that only lost the focus keeps its states; one that was fully covered can count as out of sight.
Monitor keeps the last figures and marks them "Last known"; its top line names the device that does not
answer, also one that has not answered since the app started. Until the safety monitor and the weather
station have answered for the first time, that line says "Reading…" and not that all is well. The guiding lines go too, and **Stop guiding** stays.

If a device drops mid-session, the daemon attempts hot-reconnects and raises a diagnostic; the
health pill (see §9) turns amber/red until it clears. A plan that Ara paused for the lost device
goes on by itself when the device is back. If the sky turned unsafe during that pause, it stays
paused, also when it is safe again: see "Safety monitor reactions" in §7.

### Smart Focus (Checklist → Smart Focus)

The Checklist tab has a **Smart Focus** step between Connect equipment and Polar align.

- **Main telescope** — **Run autofocus** starts the daemon's sweep with your autofocus settings and
  shows it live: the coarse search, then every probe on the V-curve, the fitted curve and the best
  position it picked, the statistics (HFR measured *at* best focus, stars, fit R², probes kept,
  duration, focuser temperature, filter) and a picture of the focused field with star rings. **Cancel**
  stops a run — including one a sequence started — and the focuser goes back to where it began if
  your profile says so. The same run record is what a sequence's autofocus leaves behind, so you can
  check last night's refocus here in the morning.
  The Focuser page in Settings has **Cancel autofocus** too, beside the button that starts it.
  When a frame near focus shows fewer than 30 stars, Ara takes it again at twice the exposure, up to
  10 s, and keeps the exposure that found more stars for the rest of that run. Your setting does not
  change, and a frame with enough stars costs no extra time. A start that shows no stars at all gets
  one longer frame before Ara gives up; a very blurred one does not, as more time does not sharpen it.
  After a full sweep on a telescope with a central obstruction (SCT, Maksutov, RC, Newtonian) Ara also
  checks the collimation in the out-of-focus pictures: below 5 % is good, 5 to 15 % is slight, more is
  significant. When it says **at least**, one side of the stars' rings is brighter, as from a tilted mirror.
  The real error can then be larger than the number, so a "slight" can be more than slight.
- **Guide camera** — a live focus readout, not an autofocus: guide scopes and off-axis guiders have
  hand-turned helical focusers. **Start** shows a live view from the guide camera with HFR, star
  count, peak and FWHM per frame, an HFR trend and the best HFR seen so far; turn the focuser slowly
  until the HFR stops falling, then **Stop**. The frames come *through the guider* (the same path
  polar alignment uses), so the guider must be connected and not guiding or calibrating, and Ara never
  opens the guide camera itself. With an **off-axis guider** the card waits until the main telescope
  has been focused this session (an OAG shares the main scope's focus) — or tick *already in focus*.

Do not connect the guide camera as the *main* camera to focus it: two programs driving one sensor
breaks guiding, and Ara now refuses that connect while the guider is connected (add `?force=true`
only if you know what you are doing).

## 4. Planning: the sky atlas and Tonight's Sky

The **Planning** tab is a full planetarium (Stellarium engine, offline once sky data is
installed). Search anything ("M 42", "NGC 7000", "Vega"), explore, and toggle display layers.
Simple Mode's **Sky Map** is the same sky: its **Layers** button and
**Display** and **Catalogs** in Standard change one set of choices, kept on the rig for every device.
Zoomed in, the sky shows real photographs, which need internet the first
time; with none, you see the drawn stars and objects, and the framing card says that photos are missing.

- **Tonight's Sky** ranks deep-sky targets for *your* site, horizon, and rig: visibility windows,
  transit times, achievable integration hours, and a 0–100 score. Tap a row to frame it.
  In Simple Mode the same list is the **Best** page (Tonight's Best): the same targets in the same
  order. The score counts what is left of the night, the hours above 30° from now to dawn, so a
  target that is about to set falls back. **Sort and filter** (always open in Simple Mode) sorts by
  best, most hours, transit or altitude now, and filters by type, peak altitude, the hours you image,
  what fits your field and the direction in the sky. With a direction the list shows the best targets
  of that side: those that stand there for an hour or more of the night, from now on with **Up now**,
  and within your imaging hours when you set them. **Up now** switches itself on after dark until you
  choose yourself.
  The small curve on a row is the target's height from dusk to dawn, over the line of the horizon; the
  bar with a dot is now.
  **Why?** on a row gives the reasons behind the score, the filter advice, the hours the target needs
  and the sub length; the calculator button beside Refresh works out a sub length for any numbers.
- **Target by coordinates** — the pin button beside the search box (or pasting a position such as
  `02 37 31.5 +71 18 16` or `39.381 71.304` into the search) takes an RA/Dec from SIMBAD, Gaia or
  your mount, as J2000 or JNow, with a name. *Add to plan* builds the same imaging run as a
  Tonight's Sky row, so the sequence slews there; *Show on sky* frames it. Recent typed targets
  are kept on the device for the dark site. In Simple Mode the same pin button is in the search box of
  the plan sheet (or type the position into any search): *Use as target* makes it the plan's target.
- **Framing in Simple Mode** — switch on **Framing** on the Sky Map, drag the sky until the box sits where
  you want it and set its angle. The plan sheet then says *Framing 35°* (and *off center* when the box is
  not on the target itself); **Clear framing** goes back to the target in the middle at any camera angle. After a restart, or on
  another device, it shows only for a target found by name, in Recent or the catalogs.
  With a rotator the run turns the camera. Without one, press **Rotate camera** on the plan sheet before you
  start (in Standard: **Rotate camera by hand** beside the framing dial): Ara takes frame after frame and shows how
  many degrees are left to turn by hand, then **Done** checks the angle once more. When two or more
  frames in a row do not solve it says how many: hold the camera still until one does. It never moves the
  mount. Closing it in Simple Mode stops the frames, and so does *Switch look* from either look.
  The run looks too. When it has centered a target and the camera is off the angle by more than your rotation
  tolerance, it pauses before the first frame and tells you how many degrees to turn. **Rotate camera** in that message
  shows the degrees left; **Resume** checks again and goes on. **Use this angle** images this target as the camera is.
  **Stop before meridian** also holds while the plan waits. With the meridian flip off, it holds again after Resume. With
  the flip on, Resume turns tracking on and flips before the first frame if it is time.
  An off-axis guider turns with the camera, so its calibration is wrong after a turn. Ara compares the camera's angle at
  each centering, and in each picture of **Rotate camera**, with the angle it had when the guider calibrated. After a turn
  of more than 1° (more for a target near the pole) it calibrates the guider again at the next start of guiding. You do
  not have to remember it, also after a turn between two plans or a restart of Ara Server. A meridian flip does not
  count as a turn. Ara needs a centering or a **Rotate camera** picture to see a turn. It may calibrate once more when it
  cannot know how the camera stood at the calibration: the first time it sees the camera's angle, or when you put the
  camera on at another angle than last night.
  Guiding that was on stops before each move of the mount to a target: a GoTo of the plan with or without centering, the
  centering again after a drift, and the one after **Resume**. It stays off while you turn the camera. It starts again
  before the next light frame, also after a Skip, or after Pause and Resume. When a meridian flip comes before that frame,
  it comes back after the flip, as **Guiding after flip** says. It stays off after a Stop.
  A frame left at 0° does not ask, except for a mosaic: the target is then imaged at any camera angle.
  Plan (in Standard: the Run window) says before the start which targets need the camera turned.
- **Catalogs** — highlight a whole catalog on the sky: colored rings mark every Messier, Caldwell,
  NGC, or IC object (or a type — galaxies, globular clusters, planetary nebulae, …), brightest
  500 first, sized by magnitude so the showpieces stand out. Toggle several at once; each catalog
  gets its own color, your picks persist across restarts, and the underlying deep-sky layer still
  supplies names and tap-to-select. The catalogs ship inside the app, so this works offline
  and without a daemon.
- **Framing** — the Frame overlay draws your camera's true field of view (from the profile optics)
  with rotation and a mosaic grid. What you frame here seeds the sequence target.
- Moon/twilight context is annotated; your custom horizon (Settings → Location & sky → Where you observe) shades the
  sky the trees actually block.

## 5. Sequencing

The **Sequence** tab is where the night gets defined.

- Build sequences in the tree editor: drag instructions from the catalog, reorder by drag,
  edit coordinates/filters inline, and **Validate** checks the plan against connected gear.
- **Deep Sky Object block** — select the block to fill in its target: a name and the coordinates. A slew
  or a **Center and Rotate** in the block goes to that target and says so. Change the coordinates of the
  step to send it somewhere else. A block without a target never moves the mount: the step fails, the
  message names the block, nothing else in the block runs, and the plan goes on after the block.
  RA 0h with Dec 0° counts as no target.
  **Center After Drift**, a **Dither** step that centers again before guiding starts, Resume, the return after
  bad weather and the search for a lost guide star all take the mount to the same place: where the last slew or
  centering step of the running block sent it. After a slew to an altitude and azimuth, a park, Find Home or
  another block inside this one, that place is the target of the block. Only for lights before the first slew of
  the block there is a difference: Resume, the return and the search already go to the place of that slew, and
  the other two do not. The trigger **Dither After Exposures** does not center again. The altitude and horizon
  conditions of the block look at the target of the block. New coordinates on a **Center and Rotate** do not
  change whether you are asked to turn the camera: an angle of 0° counts when you typed it.
- **Import from NINA** — existing NINA JSON sequences import with high fidelity (the common
  instruction set executes natively; anything unknown is shown and skipped safely). **Loop While Safe**
  and **Loop While Unsafe** follow your safety monitor: a monitor that is not connected, or cannot be
  read, is not safe. A rig with older software skips such a block, so the import tells you to update it
  first. If Ara does not know a loop condition, the block that has it does not run, and the
  import names that block before you accept it.
- Templates let you save shapes you reuse ("LRGB target", "flats at dawn").
- Start/pause/resume/abort from the toolbar; a running sequence's file is protected from edits.
- **Exposure length** — a new plan starts each filter at the length recommended for your telescope,
  camera, filter and sky, in Standard and in Simple Mode. Ara plans subs of 30 s to 10 min, and says
  so on the plan when one of those limits changed the number. Without the numbers of your telescope and
  camera (Settings → Optics; **Telescope and cameras** in Simple Mode) the plan uses your default
  exposure and says why. No camera reports its read noise. Until you enter it (Settings → **Camera
  electronics**, in Simple Mode under **All settings**), the lengths are for a typical camera, the plan
  says so, and Ara does not call a length too short. A length that you set yourself, a target in the
  queue and an imported sequence are never changed. When a length is too short or too long for your
  sky, a line on the plan says it; Start asks nothing. In Simple Mode **Use all** takes the
  recommended lengths. In Standard **Show** opens the step, and **Apply** there takes the length.
- **Run** asks when to start: **now**, **at dark** or **at a time**. The rig then waits by itself, so
  you can close the app. **Stop at dawn** is on: no light frame starts after the dawn of your
  twilight setting, and the steps after the targets still run. **Park the mount at the end** starts
  as the setting of the same name says (Settings → Unattended running → When to stop), and you can
  change it for this run. A sequence that already parks the mount starts with it on. The setting does
  not turn it on for darks, bias or flats alone, on a rig with no mount or with a mount that cannot
  park, or for a sequence that repeats as a whole, that has no **Unpark Scope** step before its first
  target (the templates that come with Ara have none), or that has no go-to while the position of the
  mount is not verified. With no park the mount keeps tracking after the run: stop or park it yourself
  before it can reach the pier. Your choices are saved as steps of the sequence, so you see them in
  the tree. A run that starts by day has no dawn to stop at yet,
  unless the sequence itself waits for the night.
- **On a night without full dark** (summer far from the equator) the sun does not go below your
  twilight setting. Plan, **Run**, Monitor and the target lists then say that it does not get fully
  dark tonight. A plan that you start at night stops at the next lighter dawn that comes: nautical
  dawn, else civil dawn. The plan sheet and **Run** name that dawn and its time. When no such dawn
  comes, or when you start by day, they say **No dawn stop**.
- **A sequence can have its own dawn stop**, also one that **Run** saved on another night. With
  **Stop at dawn** ticked, **Run** keeps it while it can still come, and names it with its offset and
  its time. A stop at a dawn that does not come that night moves to the dawn that **Run** names,
  without its offset. One that is over moves only when no other dawn stop of the sequence still comes;
  until then its targets are skipped.
- Simple Mode has no such box: the setting decides. When it is on as you start the plan, the mount
  parks after the last target, and the last square of the plan says **Parks**. When it is off, the
  mount does not park and keeps tracking after the plan ends: stop or park it yourself.
- While a run is up, the band above the tree shows the current step and, under it, what the guider
  is doing in the same words as the Live tab's guiding strip — *Looping*, *Star selected*,
  *Calibrating · North step 7 · 11.9 px*, *Guiding*, *Settling*, *Star lost* — so a long
  calibration behind "Start guiding" never looks like a stalled run.
- **Calibration frames** — the Calibration screen generates flats/darks plans as sequences and
  tracks your library's coverage against what your lights need.

### When the filter does not change

When a filter change fails, the plan does not go on with the old filter. This is the same for lights and for flats.
There are two exceptions: a step that you set to skip its block on an error, and a rig with no filter wheel.

- When the filter wheel was lost (its USB cable, its power), the plan waits up to 2 minutes for it and then
  changes the filter. The status line says that it waits.
- When the filter still does not change, the plan **pauses**. The status line says which filter did not change and
  why, for example that its connection was lost, that it is disconnected, or that it does not have that filter.
  A plan keeps a filter that the wheel does not have, also when you change something else in the plan. Correct
  that, then press **Resume**: Ara tries the change again. If nobody answers, the countdown to the shutdown
  runs as for each pause that needs you (section 7).
- Ara looks for the filter by the name that the wheel gives its slots. When no slot has that name, Ara uses the
  position that the plan gives. If the plan gives no position of the wheel, Ara looks among the names in Settings of
  the slots that the wheel does not name.
- When Ara uses the position, and the filter there has another name or none, the status line says so, and you get one
  warning in each run. If that is the wrong filter, choose the filter again in the step.
- A step that you set to stop, or to skip its block, on an error does that instead of the pause.
- A **Manual filter wheel** waits for you to change the filter, with no time limit. If you cancel that
  question, the plan pauses.
- On a rig with no filter wheel, a **Switch Filter** step fails and the plan goes on.

### Automatic refocusing (autofocus triggers)

Add autofocus **triggers** to a sequence container and ARA refocuses on its own when it matters:

- **After N exposures** — the classic cadence trigger: it refocuses before the light frame that
  follows, so not when the plan parks the mount instead. In a loop that light frame can be the first
  one of the next pass. When the refocus is already waiting for that frame and the plan or you focus
  first, it does not focus again.
- **After time** — once a set number of minutes has passed since the last autofocus (the
  long-term drift catch-all).
- **After temperature change** — when the focuser temperature drifts a set number of °C from
  the last autofocus (temperature is the dominant focus-drift driver).
- **After HFR increase** — when the measured HFR trend of your recent frames climbs a set
  percentage above the session's best. Every light frame is star-analyzed seconds after
  capture, so this reads your actual image quality, not a proxy.
- **After filter change** — the first light frame on a newly-selected filter refocuses, which
  is how per-filter focus offsets are learned (autofocus always runs on the current filter —
  it never swaps to luminance and back).

All of them yield to an imminent meridian flip, and all of them **defer during bad sky** —
if diagnostics reports clouds passing, a blocked aperture, or dew forming, the trigger waits
("Autofocus deferred — clouds passing. Will run when conditions recover.") instead of burning
sky time on a sweep that would fail, then fires as soon as conditions clear. They also wait while
the mount is parked, and refocus before the first light frame after the unpark. A **Run Autofocus**
step that comes up while the mount is parked is skipped. Without a connected mount nothing waits.
Imported NINA plans carry these triggers over natively.

When you choose to refocus on **Resume** and the plan's next step that needs focus is its own **Run
Autofocus**, that step is skipped once: the scope was focused minutes ago. It still runs if the
focuser or the filter changed since, or if more than 15 minutes have passed.

**Blurred stars during a go-to.** When a picture does not match the sky, Ara looks at its stars. If they
are far out of focus, Ara does not take the same picture again: it runs autofocus once, if your plan
uses autofocus and a focuser is connected, and centers the target again. If that does not help, the run
pauses and says that the stars are blurred. After **Resume**, Ara can run autofocus once more. When there
are hardly any stars (clouds, or a cap left on), the message says that instead. **Center** does the same
when no plan is running.

> Note: the deferral machinery is live, but the sky-condition detector that feeds it (the
> live acquisition-pattern analyzer) hasn't shipped yet — until it does, triggers fire
> normally in all conditions. No configuration is needed; deferral switches on by itself
> when the detector lands.

## 6. Imaging and monitoring

The **Live** tab shows the live story: current frame with stretch control, exposure progress,
HFR/star metrics, guiding, and **Take One** for a quick snapshot. **Live View** runs a fast
framing/focus loop when you need to point or focus by eye. When its pictures stop, **LIVE** becomes **LAST**. A
line on the picture says why, or the connection card when the link is down. If the rig ended it, Ara says "Live View stopped." and you can start it again.
When another device starts it again, it shows here too, and you can stop it from here.

When you open Ara, come back to it, or its link to the rig returns, it asks the rig what happened
meanwhile, on a phone, a tablet and a computer: the last frame of this night, the devices with a
fault, the open issues, what runs, and whether the guider still builds darks or a defect map.

- **Monitor.** One page for the whole night, opened from the bottom bar in Standard and from the
  menu in Simple Mode: what the rig does now, the target, the
  flip, safety, the weather, guiding, and the sharpness and star count of every frame. Tap a tile to
  enlarge it, hold it to open the page it belongs to. The screen stays awake while it shows. Its
  charts start when Ara is opened, in either look, and follow the run on the rig even when you have
  another sequence open. A run built in Standard shows its target and its current step, not the
  frames per filter: Monitor reads those from a plan made in Simple Mode.
- **Exposure timer.** Whenever the daemon is exposing — a sequence light, a Smart Focus probe or a
  plate-solve capture — a timer appears in the right-hand panel under **Take One** with the frame
  type and filter, the elapsed / total clock and a progress bar. It switches to **Downloading** ("Reading out the
  sensor…") once the shutter should have closed and disappears when the frame has landed. Your own Take One
  shows its progress on the Take One card instead, and Live View frames have no timer.
- **Live Stack.** With a colour camera, **Live Stack** under **Solve frame** (Simple Mode: in the plan's
  panel) adds up the lights of the night into one picture that gets cleaner with every frame. Turn it
  on and the stacked picture takes the viewer's place, with how many lights are in it. **Last light**
  brings the single frames back, a Take One does too, and **Reset** starts an empty stack. It is for
  looking: your saved frames stay as they are.
- **Guiding strip.** The guide graph runs along the bottom of the Live tab and behaves like PHD2's
  graph window (the guider *is* PHD2): RA error in blue, Dec in red, correction pulses as faint
  bars from the zero line, newest frame at the right. Dithers are marked with a dashed line and the
  settle window is shaded until PHD2 reports settled; a lost star shows as a red × on the zero
  line. Under the plot are PHD2's controls — frames in view (50/100/200/400), y range (auto or
  fixed), arc-sec / pixels, corrections on/off, and **Clear**. Beside it, PHD2's numbers over the
  frames in view, leaving out the frames taken while settling after a dither (they are the dither,
  not the guiding; PHD2's own graph counts them): RMS RA / Dec / Total, peak per axis, and the RA oscillation index. The axis is in
  arcseconds once the guider has reported its pixel scale (or you have set the guide focal length
  and pixel size on the Guider's Settings page), and in guide-camera pixels until then. Tap the
  header to collapse the graph to a one-line status. A client that connects while guiding is already
  running gets the guider's last frames (up to 400) drawn straight away. **Tune** opens **Tune Guiding**: RA/Dec
  aggressiveness, minimum move, Dec guide mode, dither pixels, the **guide exposure** (0.5 s is a
  good start on a harmonic mount; the guider has a fixed list of exposures, and for one that is not on it Ara takes the
  closest one, keeps that in your profile and tells you) and the **guide camera gain** (percent of the camera's range, 50 %
  by default; lower it if guide frames look grainy and stars are hard to find). Apply sends only these runtime-safe values to the guider, so
  guiding keeps running; equipment and optics changes live on the Guider's Settings page and do
  reconnect the guider. **More…** opens **Guider settings** for everything else the guider offers —
  multi-star, star detection, auto exposure, noise reduction, subframes, the RA and Dec algorithms,
  maximum pulses, Dec backlash, mount options, dither scale and variable delay. Each row shows the
  guider's own value until you set one; your values are kept in the profile and sent on Apply while
  guiding continues. Multi-star is on unless you turn it off; saving it briefly reconnects the guider's equipment, so it is refused while guiding (stop guiding first) - the **Multi-star** / **Single star** chip in the Guide camera window changes it the same way. Setting a row back
  to the guider's (or **All guider's**) only stops Ara sending it: the guider keeps whatever value it has,
  including one Ara sent before.
- **Guide and Polar Align wait for the main camera.** Both can turn the mount, which would spoil a
  frame. While the main camera takes a frame, or a plan is imaging, **Guide** and Polar Align's
  **Start** are off and say why. Polar Align also waits for a paused plan. Stop always works.
- **Guiding Assistant.** The Guide camera dialog's assistant button (also under Checklist → Smart Focus →
  Guide camera) runs PHD2's Guiding Assistant from Ara. Loop, pick a star and calibrate once (start
  guiding, or let a run do it), then choose how long to sample (two minutes is plenty) and whether to
  measure Dec backlash, and press **Start**. Guiding is held off while the star drifts; the dialog shows
  the RA and Dec drift, the RMS, the high-frequency RMS (your seeing), the polar-alignment error it
  implies (over 5′ its advice gives the number, and Polar Align's own when guiding measured more than twice as much) and, after the backlash test, how much Dec backlash the mount has. When it is done, the
  suggested guide exposure, RA and Dec minimum move and Dec backlash compensation (and, for a mount
  whose backlash is too large to compensate, a Dec guide mode or Dec algorithm instead) are listed, ticked,
  with PHD2's own notes; untick anything you want to keep and press **Accept ticked** to write the rest to
  the guider's profile; what was accepted stays marked **applied** and is not offered again when the
  dialog is reopened. **Start** waits while the guider is guiding (a run's or your own): stop guiding
  first, because the assistant needs the star to drift uncorrected. Run it on a calm night after polar alignment, and again after you change the
  guide camera, scope or mount.
- **Dec one way only.** When the backlash is too large to compensate, **Get guiding ready** sets the Dec guide mode to North or
  South and dithers in RA only. It takes both back when a later run finds a backlash that it can work with, and **Undo** covers that too.
  After a meridian flip, Undo does not bring North or South back. While a North or South that you picked stays, dither stays in RA
  only.
  After a meridian flip the same drift can need the other direction, so Ara sets a mode it chose back to **Auto** before the mount
  turns, and tells you. A mode you applied from the Guiding Assistant counts as Ara's too, because it comes from a measurement. A mode you picked
  in the settings stays, and Ara warns you at each flip. With another mount, also in a copy of a profile, Ara sets the Dec guide
  mode to **Auto** and turns RA-only dither and the Dec backlash compensation off, whoever set them.
- **Starting Polar Align.** Send the mount **Home** first (tube at the pole, counterweights down),
  then start. From Home its two RA turns are safe on any equatorial mount. With no view of the
  pole, point the scope at clear sky and start from there: Ara checks the whole turn first. A mount that can find Home by itself and is not there is refused ("The mount is
  not at Home"); a mount that cannot find Home is not asked: set it to its home position yourself.
  Polar Align never slews the mount and never moves its Dec axis with a motor command of its own, as
  NINA's three-point alignment; after **Done** it sends the mount Home with the mount's own Home
  command. A parked mount is refused ("Mount is parked — unpark it and send it Home
  first"); Polar Align never unparks it. There is no checklist and nothing to confirm: tap **Start**
  and the RA motor turns about 30° twice. In Simple Mode's Preflight, the polar step does not start
  on its own: start it from the shutter.
- **Turn direction.** Settings › Imaging › Polar align › **Turn direction** picks which way the RA
  motor turns: **Automatic** (east in the north, west in the south, as NINA), **East** or **West**.
  Mount drivers do not agree on which way a positive motor speed turns RA, so on some mounts East
  turns west. From Home either way is safe, and the measurement is the same: the plate solves show
  what the mount did.
- **The azimuth number is a true arc.** Ara shows the azimuth error as an arc on the sky (cos alt
  applied, "true arc" next to the number). NINA shows the angle itself, which is larger by about
  1/cos(latitude) (1.5× at 48°); Standard shows NINA's figure beside Ara's so the two compare.
  A measurement that starts more than 2° from the pole warns that the correction is less reliable (get
  closer, then run again); over 10°, check the site location and that the mount turned only in RA.
- **A mount that has just connected.** Polar Align does not move the mount in the first 35 seconds
  after Ara connects to it, because some mount drivers repeat an old position in that time. It says
  that it waits and goes on by itself, also when the mount connects again in the middle of a run;
  **Stop** works meanwhile. When the mount is not where it was before the wait, the run ends and Ara
  does not turn it: start again. A start from Home asks the mount once more whether it is at Home
  before it turns. Do not disconnect and connect the mount in another program while Polar Align
  runs: Ara may not notice.
- **Polar Align does not steer by the mount's readings.** A turn is timed: the RA motor runs at the
  fastest speed the mount offers at or below 3°/s (never faster) for as long as the turn takes at
  that speed, then stops. Before the next frame Ara watches the mount until it stands still, and
  sends the stop again if it does not. Only movement counts there, not where the mount says it is,
  and a slow or failed reading is asked for again, so a wrong or late reading does not end a run. A
  mount that keeps turning, whose connection is lost during the turn, or that Ara cannot see stand
  still within 25 seconds of the stop, ends the run with no frame taken. An answer of the mount that
  takes longer than 12 seconds does not count: on a link that is always that slow, Polar Align
  cannot finish, and Stop ends with the message to cut the mount's power even when the mount did
  stop. With AlpacaBridge 5 or 6 and an iOptron mount the same can happen when the mount itself
  needs more than about a second for each reply, or when it is slow to reply and AlpacaBridge was
  connected to it for more than half a minute before Ara was (then disconnect the mount in every
  program and connect it again in Ara). AlpacaBridge 7.0 does not have that limit.
  The plate solves say what the mount did. When the three frames show the same field (the mount did
  not turn, or the camera looks straight down the RA axis), or a turn the frames show is under 0.3 or
  over 3 times the turn the motor was told (a slipping clutch, a stalled motor), or the Dec axis moved
  too, the run ends and says so; check the mount and start again. Each turn is judged by the frame after it, so a
  mount that goes wrong turns once and no more. Started away from Home, a mount that turns the other way
  is stopped too; start again, and Ara turns it the right way. A turn that ran a few degrees long because the mount was slow to take
  its stop still measures; away from Home, Ara makes the turns after it shorter, so the scope ends where
  Ara checked that it is safe. From Home, Ara makes a turn shorter only when it could lift the
  counterweight above level. When there is no safe turn left, Ara stops and says so. It cannot take back
  the last turn: leave some room when you point near a limit.
- **One button starts Polar Align, one button finishes it.** **Start**: from Home, the RA motor makes
  two turns of 30°, never a GoTo, the camera solving a frame at each of the three stops; the circle
  through them is where the mount's axis really points. Then the camera follows your knob moves live,
  a frame a second on the guide camera. **Done**, when you are happy with the readout: Ara stops the
  mount, sends it Home, and verifies the alignment by itself with a new measurement over the same
  turn, on its own solves, not read off the live readout. This one takes a fourth point where there is
  time and room for it, so a mount that does not turn cleanly shows. It then sends the mount Home once more and
  shows the verdict: how good the alignment really is, and how far it is from your last readout. The
  mount is at Home with tracking off, ready for you to image; to adjust again, tap **Start**. **Stop**
  works at any moment, also while the mount is on its way Home, and leaves the mount where it is. A
  mount that cannot find Home by itself makes no Home trip: the verify measurement turns it back to
  where the run started. If the mount refuses Home, stands still on the way or does not get there, the run ends, the mount is
  stopped and the card says so: check the mount, send it Home and start again.
- **Polar Align's camera and frames per point.** Settings › Imaging › Polar align › *Camera* picks
  the camera for both measurements and the live readout: the guide camera (the default) or
  the main camera, with its own plate solver at the main camera exposure. Use the main camera when the
  guide camera cannot solve the pole field; Start refuses while it is not connected. *Frames per point* (1 to 5, 3 by default) is how many frames each of the
  three points takes with the mount still; they are averaged, so one bad solve does not move the
  axis, and their scatter is in the log. A point whose solves scatter more than 3″ is taken again
  once; if it is still scattered, or a cloud hides the retake, the run goes on but says the
  measurement is noisy, under the readout or under the verdict. Check focus and seeing, or take more
  frames per point.
- **How sure the readout is (#2072).** The total error shows with its uncertainty, for example
  **0.2′ ± 1.1′** (one sigma), in Standard and Simple Mode. The uncertainty comes from how much
  each point's frames scattered. A point is never counted surer than the solver can measure: about
  0.15 pixel per frame at the pixel scale of the camera that took it (guide or main camera), shared
  among the point's frames (÷ √3 for three); when Ara does not know the pixel scale it counts 1″.
  With turns of 30°, each arcsecond of solve noise is about 0.15′ of axis error.
  The screen says **inside your tolerance** only when the error plus twice its uncertainty is inside
  it. While only the error is, it says the measurement can't confirm the alignment; **Done**
  stays available. Larger turns shrink the uncertainty most: **Measurement spread**
  (Settings → Imaging → Polar align) is both turns together, 60° by default, and that measures the
  axis about nine times more surely than 20°; more frames per point help a little. The verdict after Done (Excellent, Very good, …) is rated
  on the error plus twice its uncertainty too, so a noisy measurement does not read Excellent. The
  uncertainty of the live readout covers only what the frames of each point show: a mount that shifts
  between points (flexure, a slipping clutch) is not in it. The check after Done has a fourth point
  and counts it: when the points do not fit one clean turn, the uncertainty grows, and when the misfit
  is large the result says that the mount did not turn cleanly. Check that nothing is loose, then tap
  **Adjust again**. A guide scope or camera that bends as the mount turns can fit one clean turn and still
  give a wrong axis, so Ara also works the axis out from how the photos themselves turned. When the two
  do not agree, the result is **Not rated**, its uncertainty is wide, and the screen says that the guide
  scope or the camera moves. Tighten the guide scope, the camera and their cables, then measure again. A
  repeat test then does not call its results right because they agree with each other. A bend that
  grows evenly with the turn shows in neither way, so check Polar Align against guiding too. With a Polar Aligner, the motors stop once the error is
  inside the tolerance (more moves cannot shrink the uncertainty), and the line says when the
  alignment is not confirmed.
- **Polar Align's Stop stops the mount.** Stop, a failure and the end of a run all stop the
  mount where it is, and so does Done before the mount goes Home: Ara stops both motors and checks on
  readings the mount took after the stop that it stands still (a reading that is slow to arrive
  counts too). If it cannot confirm that, the card says so: cut the mount's power and
  check the mount before you start again. Ara then stops trusting where the mount says it points,
  as after a power loss: GoTo, Park and Polar Align stay blocked. Press Home in the app (it works while
  the position is unverified, as in NINA; stop a running or paused sequence first). If only the stop was unconfirmed and the mount kept its power,
  the position is trusted again once Ara sees the mount move and then report Home; a Home that never
  moves clears nothing. If the mount lost power, was reset or its position jumped (this includes the
  power cut above), its own idea of where Home is may be wrong, and a Home may drive it to that wrong
  place: after Home, confirm by eye that the mount is really at Home, then confirm Home in the mount
  window. Ara cannot tell a real home-sensor search from a Home that drives by the mount's memory, so it
  asks you. When the mount's driver tells Ara that its Home is a real home-sensor search, Home clears the
  warning by itself in every case, power loss included, once Ara sees the mount move and then report Home;
  the mount window then says so. A Home that fails, never moves, loses a reading or happens across a
  reconnect still clears nothing. A mount with no Home in Ara: run its zero search from its hand controller or app, then
  confirm Home. The same happens when
  the mount disconnects and connects again while Polar Align is open, unless Polar Align itself sends the mount Home after
  that and the mount gets there. Every end of a run turns tracking off, so the mount
  cannot track into the pier while nobody watches. A GoTo turns tracking on again by itself; a sequence
  started over an open run needs a slew or *Set Tracking* before it guides or images. Starting
  guiding while Polar Align is still open stops the mount the same way, then gives back the tracking
  Polar Align found, because guiding needs it.
- **When something shifts while you turn the bolts.** A hard turn can make the mount slip, a tripod
  can lean, or a camera can turn in its holder. The live numbers would then be wrong without a sign of
  it. Ara sees it in the way the stars turn in the photos: the numbers go grey, the screen says that the
  mount or the camera shifted, and there is a **Measure again** button. Nothing moves until you tap it.
  Take your hands off the mount first: it goes back to where the run began and measures afresh. A shift
  too small to matter is not mentioned. **Done** still works, and its check does not use the live
  numbers. The motors of a Polar Aligner stop too, and start again after **Measure again**.
- **Which number to trust (#2072).** The two numbers measure different things. Polar Align's figure
  is the RA axis against the refracted pole, from plate solves, live while you turn the bolts; its
  azimuth is the true arc on the sky (cos alt applied, so it can read smaller than NINA's unscaled
  azimuth). The guiding residual is a lower bound from Dec drift, taken later. The live readout
  needs the camera to stand still: Polar Align turns tracking off, checks that the mount reports it
  off (and not slewing) before the first live frame and on every frame, and ends the run (*the mount
  kept tracking*, *started tracking during the live readout*, *reads as slewing*, or *is not
  connected* when tracking off is sent) when it does not. When the camera points nearly due
  east or west of the pole, the readout reads the altitude bolt poorly and the card says so: trust
  the verdict after **Done**.
  When Polar Align carries its uncertainty, the two numbers are said to disagree only when the
  guiding figure is above Polar Align's by more than twice their combined uncertainty, and the
  tooltip shows both with it (for example *12″ ± 66″ vs at least 17′ ± 70″*).
- **Stop Mount and Emergency Stop end Polar Align.** Any stop Polar Align did not send itself ends
  the run at once, even between two turns while it solves a frame or while you turn the knobs:
  **Stop Mount**, **Emergency Stop**, the meridian-flip watchdog, a **Park** or a **Home**, the
  direction pad, or the safety or equipment-fault reaction when it could not park the mount. The card
  says what stopped it, in the app's language, and no further turn starts. Emergency Stop latches before any of its other
  steps, so Polar Align cannot start a turn or switch tracking on while the rest of the stop runs.
  From Start until it ends (its solves, the live adjust loop and its own trips Home too), Polar Align holds the mount: a
  GoTo, a sync, Center, Home and Park are refused ("Polar alignment is using the mount"), and so are a
  sequence's GoTo, Park, Find Home and meridian flip; a direction-pad move is refused while it turns
  the mount. Stop Polar Align first, or tap Stop Mount while the mount moves. Emergency Stop, Stop Mount, a pad
  release and Tracking off always get through. When the sky turns unsafe, a device fault ends in a
  park, or End Night (or the unattended shutdown) homes and parks the mount, it stops Polar Align and
  the Polar Aligner first. A Home you tap just before Stop Mount or Emergency Stop does not start
  after the stop.
- **Polar Align starts only when nothing else moves the mount.** It refuses to start while the
  guider is guiding or calibrating, or while another routine holds the mount ("the mount or the
  guider is busy"): stop guiding or let the other move end, then start again.
- **What Polar Align checks before it starts.** The guider is connected and not guiding, the mount
  is connected, not parked and at Home, the site's latitude is set, the mount's clock is set (just
  after you connect, Start waits a few seconds for that), and the mount's position is trusted. A
  start that fails one of these is refused with the reason, and nothing moves.
- **A Polar Aligner's motors stop when Ara says stop.** With a motorised Polar Aligner that Ara can
  drive, Ara turns its bolts for you. Every Stop is checked: Ara sends Stop and watches for up to 3 s
  until neither motor moves, sending Stop at most three times in all. If the device never confirms it,
  the card says so (cut its power if it still moves), **Stop** sends it again, and **Resume** and
  **Home** stay off until a Stop is confirmed; then Ara waits for you to tap **Resume**. Each move
  must change the device's reported position by about the amount sent, in the right direction, or
  the motors stop ("went the wrong way", "didn't go the distance asked"). A run moves each axis no
  further than three times its first error plus 30′ (at least 10′) and makes at most 40 moves; a
  device that cannot stop on command gets moves of at most 10′.
- **Starting guiding ends Polar Align.** Polar Align holds the guide camera while it runs. If guiding
  is started while it is still open (a run's Start Guiding after the Polar Align step was left
  unfinished, a re-guide after a meridian flip, or Guide pressed by hand in the guider panel), Ara stops the
  alignment, without saving a result, and then guides. Finish Polar Align with **Done** first, and let it
  verify, if you want its result kept.
- **Polar alignment left after Align.** Each time guiding starts, Ara measures how much polar
  alignment error is really left, at no setup cost: in the first 5 minutes of clean guiding
  (dithers and settling are left out) it watches how the guide star drifts in Dec while the guider
  sends no Dec correction, and turns that drift into a polar alignment error. The
  guiding strip's header reads "PA residual · measuring 2:00 / 5:00", then e.g. **PA ≥ 48″ ·
  Excellent**, with the same bands as the Polar Align card. It catches what a plate-solve alignment
  can't see: refraction, flexure and the mount's own slop. It is a lower bound ("≥"): Dec drift at
  one hour angle shows only part of the error. The tooltip has the drift, the hour angle and
  tonight's Polar Align result to compare. "noisy" means the guiding was too rough for a firm
  figure. "n/a" means it could not be measured, and the tooltip says why. The usual reason is a mount some way
  off the pole: the guider then corrects Dec every few seconds, and the star never drifts by itself for long
  enough (Ara needs 2 minutes in all, in stretches of 30 seconds or more). Ara does not count the corrections
  instead, because the mount's gears can swallow part of them, and the figure would come out far too high.
  **Get guiding ready** measures the drift with guiding off, and that figure shows in Polar Align. Other reasons
  are lock-position shift and an adaptive-optics unit. "disagrees with Polar Align" means the figure came out well
  above tonight's Polar Align result, which a lower bound can't be: the mount shifted since the alignment, the
  guide scope bends as the mount turns, or the Polar Align figure is too low. Run Polar Align again. "too rough to
  compare with" means the uncertainty of tonight's Polar Align result is above 2′ and above half of the result (for
  example *19′ ± 13′*), so Ara says neither that the two agree nor that they disagree. Run Polar Align again.
  Guiding that stops after 2 minutes still reports what it has.

## 7. Unattended safety (the 3 a.m. story)

Ara assumes you're asleep while it works:

- **End-of-session flats**: starting a run pops the "Capture calibration frames tonight?" dialog
  in the app (or silently applies your remembered preference — set it under **Settings → Your night →
  Calibration**). Answer "Panel flats at end" and, when the run completes, ARA generates a
  matching-flats sequence from tonight's session — each filter at tonight's exact focus, gain,
  and offset — and starts it immediately (light your panel when notified); "Sky flats at
  twilight" generates a **sky-flat** sequence and starts it too — it opens by waiting for the next
  dawn and goes on by itself when the sky is right. The telescope moves then, so the mount
  must not be parked (see **Twilight sky flats** below). When the run ends after sunrise it is too
  late: Ara starts nothing, does not move the telescope, and says so. Start the flats from
  Calibration in the evening instead. The same holds when these flats paused at dawn and you press
  Resume after sunrise. Another plan also cancels them, because both use the telescope and the camera:
  one that you start while they wait, or one that still runs when the night ends. Ara says so. When the
  telescope still turns for the flats, Ara stops it before your plan begins; it never stops a move that you
  made. If that takes more than 30 seconds, your plan does not start and says why.
  Tick "remember my choice" to stop the prompt. You can always capture matching flats later from
  the Image Library instead.
- **Bias again**: with matching bias on file, the flats window leaves Bias unticked. Tick it to shoot
  new ones, after a camera update for example. In Simple Mode the Bias chip on Calibration › Darks
  does the same.
- **Flats expose themselves**: each generated per-filter set is a **Flat Panel Flats** step — it
  lights a connected flat panel, probes short exposures until the frame's mean brightness hits
  your target ADU, then captures the set at the converged exposure. Tune the target, tolerance,
  frames per filter, and whether the mount parks after flats under **Settings → Your night →
  Calibration**; the same step is available in the sequence editor's Calibration category for
  hand-built plans (manual EL panels work too — the probe measures whatever light is there).
- **Twilight sky flats**: prefer the sky to a panel? The **Sky Flats** step captures against the
  dawn sky. The generated sky sequence waits for the sun to reach the altitude you set (about
  −9° / nautical twilight by default, −1° at most), turns the telescope to a blank patch of sky, stops
  tracking, then re-probes the sky before **every** frame because twilight brightness drifts minute to minute — and stops honestly
  if the sky climbs above or falls below the usable brightness window before the set finishes.
  Set the target ADU, frames per filter, the sky patch (azimuth/altitude), the stop-above/below
  bounds, and the wait-for sun altitude under **Settings → Your night → Calibration**; the step is
  also in the sequence editor's Calibration category for hand-built plans. Wherever you choose sky
  flats, Ara says that the telescope will move and where it will point. Ara does not unpark the
  mount for them. When the mount is parked, or cannot reach that part of the sky, the run pauses
  and says why, and takes no flats until you press Resume. Guiding and tracking stop when the
  run starts, so the mount rests while it waits. When you start them from Calibration by day, the run
  waits for the sun to set before it cools the camera or moves the telescope. Ara never turns the
  telescope for sky flats while the sun is up: press Resume after sunrise, and the run pauses again
  until you press it at twilight.
- **Emergency stop**: the red **Emergency Stop** button is on every page, in both looks: on the
  status bar at the bottom of Standard, in the bar of Simple Mode and of its pages, and at the bottom of Standard's
  pages that cover the status bar (the Image Library, Stats, Calibration, Backup & Restore, the set-up wizard). It
  also stays in reach while a window, a question or the warning before a meridian flip is open: one hold sends the stop,
  and the window stays. In Standard a window that Ara opens by itself waits until your finger is off the button. The safety alarm has one of its own. Press and hold it for 2 s ("Hold to confirm"; letting go early sends nothing).
  With a keyboard or screen reader, activating it opens a "Stop everything now?" confirmation
  instead (in Simple Mode, press it again within 3 s). Before anything else it latches the stop, so a
  polar alignment cannot start another turn meanwhile. It then makes the daemon abort the running sequence, stop the mount where it is (it never parks), halt the rotator (it stops where it is), stop the dome, the focuser and the flat panel cover, abort
  the in-flight exposure, stop the guide-camera focus loop, the Bahtinov readout, a running autofocus and polar alignment, stop guiding, stop the mount and the Polar Aligner again if a polar alignment was running, switch the flat panel light off, and switch the camera's cooler off — then reports honestly what each step did (an unreachable mount is called out loudly so you go check,
  never papered over). Of the dome it stops one that turns and a shutter that opens. A shutter that
  is closing finishes closing, so that the rain does not get in, whether you, a plan or bad weather closed it. A roll-off roof
  does so only when the mount is parked. If it is not parked, or Ara cannot tell, the roof stops, so that it does not hit the
  telescope. It then stays part way open: the message tells you, and you close it when the telescope is clear. If the dome
  turns while its shutter closes, both stop and the shutter closes again. If the shutter does not
  start to close again, or Ara cannot tell how it stands, the message says that it may be open. If it does not report
  within 5 minutes that it is closed, you get a critical alert. The
  focuser and the flat panel cover stop where they are, and Ara does not move them back. One that has no stop finishes its move. The
  dome's own **Stop** button stops a closing shutter too. A panicked double-press is ignored while the first stop is running.
  If the stop did not reach the rig, or a step failed, the message has a **Send again** button: one press sends one
  more stop.
- **Stop Mount**: while the mount moves by itself, one tap stops it from every page. Standard has the
  red **STOP MOUNT** button. Simple Mode has "The mount is moving" with **Stop mount** among its
  messages (on Monitor under the top line); it goes when the mount stands. It is not there where
  the page has a Stop for that move already, and a small correction shows it only once it takes longer than 3 s.
- **Stop the plan with the keyboard** (Simple Mode): press **⌘.** / **Ctrl-.** twice within 3 s. It
  works on every page, also with a window or Settings open.
- **When another stop fails**: the same goes for the stops of the mount, a plan, calibration frames,
  polar alignment, the Polar Aligner's motors, guiding, the Guiding step, the Guiding Assistant and the rotator. When one is refused,
  gets no answer or cannot be sent, a message says what may still move, and why. It stays, in both
  looks, until you close it or a later stop works. **Send again** sends the stop once more.
- **Audible alarm**: when anything above reports UNSAFE, the app shows a red alarm over every page at
  once and, after a short silent delay (default 5 s — silence it from the screen before it ever
  rings), loops an alarm tone until you silence it or, for the weather, conditions
  clear. Press **Silence**, or on a keyboard Tab and then Enter; other keys do nothing, so typing
  cannot silence it. The alarm ends a move of the mount by hand. An Emergency Stop you press on this
  device raises no alarm on it; other devices still get one, and there it rings until somebody
  presses **Silence**, also when the weather turns safe meanwhile. An Emergency Stop from the time
  the app had no link to the rig does not ring. When the link comes back by itself and the rig still
  has what the app missed, the app shows a message with its time, which stays until you close it. This
  message does not come when the app missed more than 1000 events of the rig (each guide frame is one,
  so a phone that sleeps for long is enough), when the app or the rig started again, or when you press
  Connect on the rig card. The rig's own notice of the stop is under the bell in each case, and Simple
  Mode also shows it as a message. When you open the app, come back to it, or its link to
  the rig returns, the app asks the rig whether conditions are unsafe. If they are, the alarm shows
  with the reason and the time since when. It rings if a plan is on the rig or if the link was lost;
  if you open the app with no plan on the rig, it shows without the tone until a plan starts. If it is
  safe again, the alarm ends. If the rig cannot tell, an alarm that rings goes on; it cannot tell
  while a wind, humidity or dew point sensor of your station fails, and the alarm then names the
  sensor. An alarm you silenced stays silent until conditions turn unsafe anew. Pick the tone and
  delay under **Settings → Notifications**; the master switch is
  **Play a sound for safety alerts** there.
- **What the alarm needs to wake you**: the tone plays at the volume of the device, and Ara does not
  change that volume. Turn it up before you sleep; on Android it is the media volume, not the ring
  volume. The app rings only while it is open. On a phone or a tablet keep the screen on too: the
  system can stop an app behind a dark screen. Simple Mode's Monitor page keeps the screen on while it
  shows. On a computer keep the computer awake. "Before you sleep" names the device that will ring. It
  warns you when **Play a sound for safety alerts** is off, and then does not call the night good. A Linux
  computer that rings also warns on its own screen when it cannot play a sound. Ara cannot check the
  volume, nor the sound of another device.
- **Safety monitor reactions**: with an Alpaca SafetyMonitor connected, the daemon polls it every
  10 seconds and reacts the moment it reports unsafe, per **Settings → Unattended running → When
  to stop → "On unsafe weather"**: pause the sequence + stop guiding + park + close the dome (the default),
  park only, abort + park, or notify only. The app gets a `safety.unsafe` alert before the action runs. If
  **auto-resume when safe** is on, the daemon waits your configured delay after conditions clear,
  unparks, restores tracking, and resumes the paused run — verify pointing afterwards unless your
  sequence re-centers its target. If you resume the run and pause it again during that delay, it is
  yours: Ara leaves the mount as it is. A plan that you paused before the sky turned unsafe also
  waits for your **Resume**. If its last frame was still running when the sky turned unsafe, that
  **Resume** brings the mount out of its park once it is safe, and waits for an open dome, as below.
  If the plan already stood still by then, unpark the mount yourself first. The same holds for a plan
  that Ara paused because the disk is full or because guiding ran away. (Guiding that works again ends
  its own pause, if the sky was safe the whole time.) With auto-resume off, a
  notice tells you when it is safe again that the plan stays paused. A run that is paused *awaiting you* (e.g. after a failed flip)
  is never auto-resumed. The same goes for a run that Ara paused for a lost device before the sky
  turned unsafe: the mount is parked, so Ara tells you when it is safe again and waits. Get the
  rig ready (dome open, mount unparked), then press **Resume**. When the camera, the mount or the
  guider is lost while the weather has the run paused, auto-resume waits until it is safe and the
  device is back, and leaves the mount parked until then. If the device does not come back, Ara
  tells you, and the run waits for your **Resume**.
- **The dome in bad weather**: with "Pause + park + close dome", Ara closes the dome only when the
  mount reports that it is parked. If the mount does not park, or the shutter does not close, the
  dome stays as it is and a critical alert tells you to go to the rig. A close that fails within a
  minute is tried once more first. Ara never opens the dome. When it is safe again Ara tells you:
  open the dome, then press **Resume**. Ara then
  unparks the mount, turns tracking on, centers the target again and goes on. Resume is refused
  while the dome does not read fully open. If the dome does read fully open, auto-resume goes on by
  itself. After an Emergency Stop, and while the rig shuts down, Ara does not
  begin to close the dome. A shutter that is closing already finishes, and a roof too if the mount is parked.
- **Weather thresholds**: beyond the boolean safety monitor, Ara can react to the numbers from a
  connected weather station — turn on **Settings → Unattended running → When to stop →
  "React to weather-station thresholds"** and set your wind (km/h, sustained or gust), humidity (%), and dew-delta (°C)
  limits. A breached threshold is treated exactly like the safety monitor reporting unsafe: your
  configured action runs and the alert names which threshold tripped ("wind 54 km/h over the 36
  km/h limit"). Auto-resume waits until every source — monitor and weather — reads safe. Off by
  default; a sensor your station doesn't report is simply skipped. A sensor that went over its limit
  and then gives no reading still counts as unsafe, and so does a safety monitor that reported
  unsafe and then stops answering. If a plan waits for it, Ara tells you which one: to go on without
  it, disconnect it. A lost weather station or safety monitor has **Disconnect** too: on its page in
  Standard, and under ⋯ on its row in **Settings → Devices** in Simple.
- **When nothing watches the weather**: with "Pause + park + close dome", if you disconnect the last
  source of a bad reading, or switch the weather limits off, and no other source gives a reading,
  Ara says "Nothing watches the weather now". It does not go on by itself then, also with
  auto-resume on and without a dome. Open the dome if you have one, and press **Resume**: Ara
  unparks the mount and goes on. A source that you connect again is watched again.
- **Guide star lost**: when the guider loses its star for more than 30 s (a cloud), the run pauses
  under **"On guider lost"** and resumes on its own as soon as the guider locks on again.
  After 3 min Ara starts checking the guider's own frames once a minute: while they are starless it
  waits; once stars are back and the guider still has no lock (the mount drifted while unguided),
  Ara stops guiding, re-centers the target by plate solve, restarts guiding and resumes the run,
  with an Info notice saying so. If the solve or the restart fails it warns once and tries again
  after 5, 10, then every 15 min; it never parks. It stands aside while the safety engine holds
  the rig, hands over as soon as you pause, resume or stop the run yourself, will not slew to a
  target that has sunk below your horizon limit, and tells you once when the daemon has no plate
  solver. When the sky was also unsafe during the pause, Ara moves nothing for the star: the plan
  goes on by auto-resume when safe, or waits for your **Resume** (not so when your safety policy
  only notifies). A dither that must restart guiding after a gap of 3 min or more re-centers first too.
- **Dec guiding runs away**: when the Dec error keeps growing for 10 guide frames in a row while the
  Dec corrections are at the guider's Max Dec Duration (a wrong Dec direction after a meridian flip
  does this), Ara
  stops guiding and runs **"On guider lost"**, with a notification. Calibrate the guider again
  (after a flip, check the guider's **Meridian flip reverses Dec** setting), then start guiding: once
  guiding has settled, a paused run resumes on its own.
- **Guider loss mid-sequence**: if the guider connection drops while a run is executing, the
  daemon applies **Settings → Unattended running → When to stop → "On guider lost"** immediately —
  pause the run (default), skip the current target, or abort — while §63.3 process recovery
  tries to restart the guider daemon in the background. A *wedged* guider (socket alive, RPC
  unresponsive) is caught the same way by an active liveness ping. When recovery succeeds, ARA
  reconnects automatically within your "guider retry timeout" window and notifies you — just
  Resume the paused run; if it can't reconnect in time, reconnect manually (the top-bar Guider button → the connection card).
  The daemon restart only applies when the profile's guider host is the SBC itself (`localhost`,
  its own name or address). A guider running on **another machine** (PHD2 on a laptop, say) is
  not ARA's to restart: you get a "Guider connection lost" notification, ARA keeps retrying the
  connection for the same retry window, and reconnects when that machine's guider is back. The
  same rule gates the guider restart action (`POST /api/v1/equipment/guider/restart`), which
  only restarts the SBC's own guider daemon. If the SBC does not let Ara restart the guider, a
  notification says so, and Ara does not claim that it did.
- **Meridian flips** run a guarded pipeline when flip safety (**Extra care on flips when you are
  away**) is on, the default: a pre-flight check (predicted altitude, mount health, required
  equipment), an in-slew watchdog (a stall, 2 minutes without a position, and a timeout), a
  pier-side check as soon as the flip slew ends, a post-flip plate-solve gate when **Re-center after flip** is on (up to 5 plate solves, with the **Wait between tries** setting between them, 0 by default; a solve that says the scope is more than 2° from the target stops it at once, and imaging does not resume on an unverified pointing), and a
  safe-rest fallback (park or stop tracking, guider stopped) if anything fails. If the mount
  reports the same pier side after the slew, the flip fails before Ara re-centers or restarts
  guiding. With flip safety off, Ara warns you at once and continues. For a mount that
  misreports its pier side, leave flip safety on and turn off **Use telescope side of pier**
  (next item).
- **Use telescope side of pier** (Settings → Unattended running → When to stop, on by default)
  lets Ara trust the pier side the mount reports: it skips a flip the mount says is already done
  and checks the side changed after the flip. Turn it off only if this mount reports the wrong side.
  Leave it on for a mount whose driver works the side out from the hour angle: Ara remembers the side
  the mount was on before the meridian. With the switch off, Ara flips by time alone and does
  not check the pier side afterwards, so watch a flip by eye. The other flip checks stay on.
  When clouds, a pause or a long wait before the first frame (cooling, autofocus) hold a plan past the whole flip
  time, Ara flips before the next frame if the mount was on this target before the meridian. If a go-to turned the mount in the meantime, it stays
  on its side and only the flip routine runs once more.
  Ara may not know how the mount got past the meridian: the plan has no go-to, and Ara Server was off, or first connected to the
  mount there. Then Ara takes no picture. It stops tracking and guiding, tells you, and the plan waits. Check that the mount can move
  freely, then press **Resume**: Ara turns tracking on again and makes the meridian flip before the next frame. If the mount was
  on the right side already, only the flip routine runs once more. A plan that starts with a go-to never asks this.
  A mount that reports no side at all needs no change. Ara treats it as if the switch were off:
  it flips once for each target by time alone and cannot check the side afterwards, so watch a
  flip by eye. If the flip go-to leaves such a mount on its old side (a mount set to flip later
  than 5 minutes past the meridian can do this), Ara cannot tell and does not try again.
  A run built from Plan, a mosaic, Add to Sequence or the Simple Mode queue has one Meridian
  Flip trigger per target, which covers all its filters, so the next filter does not flip the
  same target again. A run from **Resume Target** or from a starter template has no Meridian
  Flip trigger: add one in the editor, on the row that holds the target's filter loops, or it
  will not flip. With the switch off, or on a mount that reports no side, the flip routine can
  still run a second time while the target is less than 10 minutes past the meridian: when the
  same target is queued twice, when you stop a run and start it again, when a run made before
  this version changes filter (create the run again), or when mosaic panels sit very close
  together. So can a run that starts just after the target crossed the meridian. The mount stays
  on the side it is on, but the whole routine runs (settle, re-center, guiding); if the re-center
  fails, the run pauses like any failed flip.
- **Where a flip goes:** to the target the plan last went to (its Slew to RA/Dec or Center step), not to
  where the mount happens to read. If the mount points more than 1° away from that target, Ara first checks that the target itself
  is far enough past the meridian. If it is not, nothing moves: Ara alerts you and pauses the run. Resume
  then takes the mount back to the target first. A plan with no target,
  or one that has moved on to a flat panel or the zenith, flips to where the mount points.
- A flip that comes due at a filter change runs before the change: it re-centers through the
  filter that just finished.
- **Confirm a flip on each profile.** Until you confirm one, every flip sends a critical alert at
  least 60 s before the mount moves. The alert and the Sequence tab say how long it is until the mount moves, the wait for
  the meridian included (often about 10 minutes). The app shows the same countdown in a popup with a
  sound, on every screen, also when you open the app during the wait. Press **Stop run** there if the
  scope could hit the mount; the mount then tracks again, and the popup offers **Stop tracking** and
  **Park**. **OK, keep going** closes it and the flip goes on. The sound follows the **Sound alert**
  setting. A phone app in the background can't ring: only the notification reaches you there. Watch one flip from
  start to end. When it completes, Ara asks you to confirm it under **Settings → Unattended
  running → When to stop**: press **Confirm** if the scope cleared the mount and tripod and
  frames and guiding came back on target. If Ara saw no pier side change (the mount reported
  none, the same side with flip safety off, or **Use telescope side of pier** is off), check the
  flip by eye before you confirm. Ara never
  confirms on its own; an optics change, **Re-arm** or a new profile (also a duplicate) asks
  again. **Re-arm** also drops a completed flip you have not confirmed, for example after you
  re-balanced the rig.
- **Set the meridian pause per rig.** **Stop before meridian** is how long before the meridian
  Ara stops tracking, so it can flip before the mount stops on its own. Pick 5, 10, 15, 20 or 30
  minutes; there is no off setting. Where the camera or rotator can reach the tripod or pier, or the
  mount stops tracking on its own near the meridian, pick a longer time. Simple Mode's Mount window
  has the same choice.
  It also holds while a plan waits for you: after your Pause, at a *Wait for User* step, at the question to
  turn the camera, or when something failed and needs you. Ara then stops tracking and guiding, tells you, and
  the plan stays paused. Press **Resume** to go on: Ara turns tracking on again, and a flip that is due comes
  before the next frame. If tracking does not come back on, the plan takes no frame and says why. If you
  turn tracking on yourself, Ara does not stop it again before that meridian. A pause that Ara ends by itself, such as for a
  lost guide star or a device that it connects again, is not covered. Nor is a plan that waits for you to change
  the filter on a **Manual filter wheel**: that plan is not paused. Nor is a wait that begins after the target crossed the
  meridian, before the flip. In these cases the mount tracks on, and only the clearance limit below stops it.
- **Set a clearance limit where the camera can reach the mount** (#1589). Near the zenith a long
  imaging train or a rotator can swing into the pier or tripod even before any flip is due.
  Turn on **Clearance limit** under **Settings → Unattended running → When to stop** and set
  **Highest safe altitude**: point the scope higher by hand with the stop controls ready, at the
  rotator angle where the camera comes closest, and set a few degrees under where it gets close.
  While it is on, Ara refuses a GoTo, a plan's slew, a Center step or a meridian flip to a target
  at or above that altitude, and nothing moves. If the mount tracks up to it, Ara stops tracking
  and guiding, pauses the run and sends a critical alert saying why; it never slews or parks the
  mount on its own. Slew to a lower target before you turn tracking back on. The limit is off on
  a new profile and on an upgraded one, it is one value per profile (it does not follow the
  rotator angle). Simple Mode's Mount window shows it, on a row that opens this page.
- **Starting guiding yourself while a run is paused:** **Guide** on the guider panel starts guiding,
  calibrating again only where a plan would, but the run stays paused. Ara says so when guiding
  works; press **Resume** to go on. The guider panels in both looks show that the run is paused, with a
  **Resume** button. If you press Resume while the guider still calibrates, Ara waits
  for it and moves nothing meanwhile. If nobody resumes the run, the unattended shutdown still comes: its
  full wait starts again when the start of guiding ends.
- **Guiding after a flip:** the first flip on a mount makes a full guider calibration (a few
  minutes). Ara compares it with the one from before the flip and saves whether this mount needs
  Dec reversed, as the guider's **Meridian flip reverses Dec**. Later flips reuse the calibration.
  Ara learns this only from calibrations it saw being made, one on each side of the pier; otherwise
  the next flip calibrates again.
  Ara never changes a value you set yourself. If Dec still runs away after a flip, change that
  setting and watch the next flip.
- **Flip timer:** the Live screen counts down to when imaging stops for the flip, then to when the
  mount moves.
- **If the guider cannot calibrate:** a Simple Mode plan, at its first guiding start of the night or after
  a flip, goes back to the earlier calibration, guides on it and says so. No plan does that when Ara knows
  that the earlier one is wrong: with an off-axis guider after the rotator or the camera turned, and on
  every rig after a change of the guide camera, the guide scope or the mount. Then guiding does not start.
  Ara tries once more when that can help, and the run pauses and says why, for example "the old calibration
  no longer fits, because the rotator turned". Check the guide star and the sky, then press **Resume**: the
  guider calibrates again.
- **If guiding does not start again after a flip**, Ara asks the guider a second time (a Simple
  Mode plan asks for a new calibration first and for the earlier one second, or for a new one again
  when the earlier one no longer fits). If the guider's link
  dropped during the flip, Ara first waits for the guider to reconnect by itself, for up to the
  **Guider retry timeout** (60 s unless you changed it). If guiding still does not start, Ara
  takes no more frames, leaves the mount tracking on the new side (it does not park: the flip
  worked), pauses the run and sends the critical alert **Guiding did not come back after the
  flip** with the guider's reason. Check the guider, then press **Resume**: Ara starts guiding
  again before the next frame (see **Guiding comes back by itself** below). If **Unattended
  shutdown** is off, nothing parks the mount while
  the run waits: it keeps tracking, and the plan's own end steps (park, warm the camera) do not
  run until you press Resume or Stop. This is the same at every flip of the night and for every
  plan, unless **Guiding after flip** is set to **Do not resume guiding**.
  - **If the mount was parked while the run waited** (by the unattended shutdown, by you or by the
    weather reaction), Resume keeps the run waiting and says so: no frame is taken on a parked
    mount, and Ara does not unpark it. Unpark the mount, then press Resume. On a plan with a target,
    Resume first takes the mount back to the target and plate-solves, since an unparked mount points
    at its park position. Guiding then comes back before the next frame.
- A failed flip **pauses the run resumably** ("needs your attention") instead of killing it. With
  flip safety on, the mount is parked (a mount that cannot park has its tracking stopped instead).
  Sort the rig out, then press **Resume**. No frame is taken
  on a parked or stopped mount, and the flip is tried again before the first frame when one is
  still due.
  - **A plan with a target:** Resume takes the mount back to the target and plate-solves to
    confirm the pointing, whichever Resume choice you pick. If the failed flip parked the mount,
    Resume unparks it first. If you unparked it yourself, Resume still goes back to the target,
    so no frame is taken from wherever the mount was left. The one exception: when the target is
    below your horizon limit, Resume goes on as usual and the plan's own conditions decide what
    runs next. If the mount is still on the side the flip must leave when it gets there, the flip
    runs at once and the plate solve is left to it.
  - **Resume waits, and the Sequence tab says why,** while conditions are unsafe (the safety monitor or
    your weather limits, unless your safety policy is "take no action"), while the target is
    inside your profile's pause around the meridian or would reach it in the 5 minutes Ara may
    need to bring the mount back (the Sequence tab says how many minutes to wait), or while the mount
    is parked and the target is below your horizon limit.
  - If Ara cannot bring the mount back, the run waits for you again and says what happened. A
    mount that the failed flip had parked is parked again.
  - **Stop Mount while Ara brings the mount back** ends the move at once. Ara leaves the mount as
    you stopped it, and the run waits for you. The same holds for Stop Mount at any moment
    of the flip, also while Ara waits for the meridian, and during any GoTo of a plan: the mount
    moves again only after you press Resume, and no countdown to a park starts. A countdown that
    already ran ends. A meridian flip that comes due at that moment waits for Resume too. If the
    guider is calibrating, it stops, because a calibration moves the mount; a plan that was
    starting guiding does it again after Resume. When Ara was starting guiding again after it had
    lost the guider, guiding stays off and a notice says so: start it before you press Resume.
    Guiding that already runs goes on. It is the same
    while Resume centers the target again or focuses: that ends, the run stays paused, and the next
    Resume centers it again. When Ara was about to go on by itself (after bad weather, or after a
    lost guide star or guider connection), it leaves the mount and waits for your Resume.
  - **If Ara itself parks or stops the mount** (bad weather, a fault) during a GoTo of the plan or
    during a flip, and the plan was not paused for it, the plan waits for you and says so. The
    countdown to a park then runs as usual. When the flip was already done, a plan that the weather
    paused goes on by itself once it is safe again.
  - **A park made after the flip failed** (from the app, by the weather reaction or by the
    unattended shutdown) is not undone: Resume keeps the run waiting until you unpark the mount
    yourself. Ara cannot see a park made with the hand controller.
  - **A plan with no target** (frames at the current position), **a mount that was parked by
    something other than the failed flip, or a mount that is stopped or not connected:** the run
    keeps waiting and says so. Unpark the mount and point it yourself, then press Resume.
  - **Guiding comes back by itself.** With flip safety on, a failed flip leaves the guider
    stopped; with it off, Ara starts the guider again where the mount stands. If the run was
    guided, Ara starts guiding again after Resume, before the next frame, the same way as after
    a flip that worked: a Simple Mode plan calibrates again, other plans follow **Guiding after
    flip**, and Ara asks the guider a second time and waits for a dropped guider link as above. The
    Sequence tab shows "Resuming guiding" or "Recalibrating the guider" meanwhile. The same happens
    when the flip itself worked and only guiding did not come back. An unguided plan is left
    alone. So is a guider you already started yourself, unless Ara has to move the mount back to
    the target: then Ara stops it before the move and starts guiding again, as above, once the
    mount is there. With **Guiding after flip** set to **Do not resume guiding**, Ara still stops
    it before the move but does not start it again: the alert after the move says so, and the
    frames are unguided until you start guiding yourself. A plan that dithers does not dither
    until guiding is back.
  - **If guiding does not start, no frame is taken.** The run waits for you again, and the Sequence
    tab and the critical alert **Guiding did not start again** give the guider's reason. Each
    Resume is one more try. Ara does not start guiding on a mount that is parked, not tracking
    or still moving; it says so and waits. A mount parked while the run waits keeps it waiting
    until you unpark it, also after you chose to carry on unguided. To carry on unguided, set
    **Guiding after flip** to **Do not resume guiding** (Settings → Unattended running → When to
    stop) and press Resume, or stop the run. That setting stays set: while it is, Ara does not
    start guiding again after any later flip either, on this night or the next. Set it back when
    you guide again.
  - **Pause while Resume is still moving the mount or plate-solving:** the mount finishes that
    move, then the run stays paused. A safety pause at that moment is kept the same way.
- **Unattended shutdown**: if a failure pauses a run and nobody responds within the configured window
  (30 min on a new profile), the daemon puts the rig to bed — guider stopped, mount parked,
  accessories disconnected, cooler warmed gently at your ramp rate, camera last — and leaves a morning
  summary. When the camera's temperature cannot be read, the warm-up starts at the temperature the
  cooler was set to. Any sign of you (opening the app, closing the alert, any command) starts the full wait
  again, for as long as the run still waits for you: one tap does not leave the rig powered all night.
  **Resume** or **Stop** ends the countdown. When the app that controls the rig connects again by
  itself, or reads in the background, that is no sign of you. A second app that only watches is one
  each time it connects, so close it before you go to bed. Ara tells you the time of the shutdown when
  the countdown starts, and again 5 minutes before it; a new start of the wait says nothing. With a
  wait of 5 minutes or less, the second notice comes soon after your first sign instead, and only once
  until the run pauses for a new failure. If you interrupt a shutdown that has begun, it stops, and
  the full wait starts again while the run still waits. After a finished shutdown nothing counts down
  until a run pauses for a new failure. Your own Pause, a plan's own wait-for-user step and a run held
  by your **Stop Mount** have no countdown. Configurable under Settings → Unattended running → When to
  stop; turning it off also stops a countdown that already runs.
- **A question before gear moves**: while a plan runs, Park, Home, a filter change, a rotator turn, the
  dome and the flat panel ask first, in both looks. Ara also asks when the rig cannot say whether a
  plan runs. Stop never asks.
- **Where notices show**: the **bell** in both looks opens the list of what the rig reported, with the
  number of unread ones on it. Simple Mode also shows warnings and critical notices as messages over
  the page; they stay until you close them.
- **What needs you right now**: a run that waits for you, a cooler that gets no power, a device that
  failed, dew, or a guider that could not calibrate. Simple Mode shows each as a message, Standard
  as one window over any tab, with the buttons that help (Resume, Reconnect, the settings page) and
  Emergency Stop. It goes by itself when the trouble is over. Close puts it away until the trouble
  comes back.
- **Notifications**: at night, warnings and errors about equipment, the plan, storage and safety
  go up one level of severity, if **Settings → Unattended running → When to stop → "Louder alerts
  overnight"** is on. Night is astronomical darkness, or the hours you set there. With Pushover
  set up, a critical message goes to your phone with high priority. For Pushover, Ara needs two values:
  the API token of an application that you create on pushover.net, and the user key from your account
  page there. A critical message does not start the alarm tone. The tone rings
  for unsafe conditions, an emergency stop, a mount that stops tracking in a plan, and a meridian flip
  that you have not confirmed.

### Shutting down at the end of the night

Never pull the plug on a computer that still runs. The **power button**, directly right of the
settings gear in both looks and on a phone, shuts the rig's computer down in the right order. A press
only opens a window: nothing happens before you press **Shut down** in it.

- The window names the plan it would end, if one runs. The rest of that plan is lost.
- **The mount does only what you choose**, each time anew. *Leave it where it is* is chosen already:
  the mount makes no move, and its tracking goes off. *Send it Home* and *Park it* move the mount, so
  look that nothing is in its way. A parked mount stays parked.
- Then the rig stops guiding and everything else it does, disconnects the devices, warms the camera if
  its cooler is on (up to 30 minutes) and shuts its computer down. The window shows each step. You may
  close it, go to another page, change the look or put the phone away: the rig goes on by itself. The
  button is lit meanwhile, and a press shows the steps again.
- **The camera is warmed to +10 °C, or on a colder night only as far as the outside air allows.** Once
  the sensor gets no warmer and its cooler has nothing left to do, the rig switches the cooler off and
  goes on. Meanwhile the window shows the camera's temperature and about how long it still takes; on a
  cold night it is done sooner than that.
- **Cancel the shutdown** works until the computer goes down. The rig ends the step it is at and stops
  there. **Emergency Stop** is in the window too, and it ends the shutdown as well.
- **If the mount does not get where you sent it, or does not confirm that its tracking is off, the
  computer stays on.** The rig stops there, the camera stays cold, and the window and a critical
  notice say why. Check the mount and try again. If the mount has no power any more, disconnect it in
  Ara first. With no mount connected, Ara cannot switch its tracking off: it says so, and you check it.
  While Ara has lost contact with the mount, or is still connecting to it, nothing can be started.
- **A mount that Ara loses after its tracking was confirmed off does not keep the computer on**, for
  example when you cut the mount's power while the camera warms up.
- **If the camera does not warm up as it should, the computer still shuts down.** The window says that
  the camera may still be cold, also when the power may go. A camera Ara has lost contact with cannot be
  warmed up: the window says so before you start.
- A shutdown does not start while the rig installs an update, or formats or checks a drive. One of them
  started during the warm-up keeps the computer on, with a critical notice.
- **Cut the power only when the window says "You can switch the power off".** That is a minute and a
  half after the rig left the network: before, its computer may still be writing. Ara cannot see the
  computer any more then, so wait longer if one of its lights still flickers. If the rig answers again,
  the window says that it did not shut down.

When the power may go, the window also reminds you to put the cover on the telescope and to switch the
mount off.

**Keep the computer on** in the same window ends the night in the same way, but the rig's computer
stays on, for example to copy the night's pictures. The window then reads **End the night**, and so does
its button. The mount choice, the warm-up, Cancel and Emergency Stop are the same. At the end the window
says "The rig is done for the night" and what is left to do: cover the telescope and switch the mount
off. The computer still runs, so shut it down with Ara's power button before you cut its power. If the
mount is not at rest, the rig stops there and says why, as with a shutdown. If Ara loses contact on the
way, the rig goes on, and the window says how it ended when Ara has contact again.

If a part of the rig's software is missing, Ara cannot shut its computer down, and the power button
offers no **Shut down**. You can still end the night with it, but do not cut the computer's power while
it runs. Update the rig's software, or install it again: then the button can shut the computer down.

**Restart instead** in the same window does the same as a shutdown, but it does not warm up the camera,
and at the end the computer restarts. Ara connects again by itself after a minute or two and says that
the rig is back. After five minutes without it, Ara says what to check.

With no rig connected the button is off. A rig with older software cannot be shut down with it: it
would move the mount without asking you, so Ara says that the rig needs an update.

### Updating the software on the rig

**Settings, Software & updates** shows the versions of the app, Ara Server with Ara Solver, Ara Guider
and AlpacaBridge. A small dot on the settings gear says that something newer is there. **Update now**
updates everything on the rig's computer (the SBC) in one go: it saves your settings, installs the new
versions and tests that they answer. If they do not, the old versions and your settings come back by
themselves where possible, and the page says so.

- An update does not start while the rig works or the mount tracks. Ara says why, and never stops
  anything for it.
- Leave the SBC switched on. You may close the page or the app: the update goes on. Every other device
  that uses the rig says that the SBC is being updated instead of warning you of a lost rig.
- An SBC with an older AlpacaBridge updates that first, and then the rest by itself. AlpacaBridge's own
  update has no way back to the old version.
- Without internet at a dark site nothing changes: the page shows what is installed, and Ara works.
- The app itself is not updated here. If it is older than Ara on the SBC, it says so.

### Reaching the rig from another network

**Settings, Remote access** connects the rig's computer (the SBC) to Tailscale, a private network between
your own devices. You then reach the rig from anywhere, without a change to your router. You need a
Tailscale account.

1. Press **Turn on**. The SBC installs Tailscale, which needs internet on the SBC and can take a few minutes.
2. Press **Open the sign-in page**, or scan the code with another device, and sign in. The page in Ara goes
   on by itself.
3. Install the Tailscale app on the phone or computer that you use away from home, and sign in there too.
4. Press **Remember this Tailscale name on this device**. On another network, tap the rig on the connect
   screen.

- The page shows which Tailscale account the rig is linked to, also while remote access is off. When
  Tailscale on the SBC does not answer or does not name the account, the page says that it is not known.
- **Unlink** takes the rig out of that account. It needs internet on the SBC: without it remote access is
  turned off, but the rig stays linked, and you have to press **Unlink** again later.
- A busy rig holds back neither **Turn off** nor **Unlink**. Only wait until another change on this page has
  finished.
- Everybody on the rig's own network can use this page, so keep its Wi-Fi password to yourself. Everybody
  whom the Tailscale account lets in can control the rig, its mount included.
- The sign-in ends after some months (180 days by default); the page shows the date. Then somebody has to
  sign in again on the rig's own network. To keep an unattended rig reachable, choose
  **Disable key expiry** for it on Tailscale's admin page.
- If you turn it off while you are connected through Tailscale, you lose the rig and can turn it on again
  only from its own network. Ara asks first.
- An SBC with an older AlpacaBridge has to be updated first, in **Software & updates**.

### A newer version of the app

When a newer version of the app is out, a short message says so, with a link to the download page. Ara
downloads and installs nothing itself. In Simple Mode the message is with the others on the main screen;
in Standard it is a line under the top bar. On the start screens it is a line at the top.

- The app asks one internet address at most once a day. The request says nothing about you or your rig.
  Without internet the app says nothing, and works as usual.
- With a beta you hear of newer betas and of the final version. With a final version you never hear of
  a beta.
- The message waits while a plan runs or is paused. Close it, and that version is not shown again.
- To turn it off, switch off **Tell me about newer versions of the app** in **Settings, Software &
  updates**. The switch is kept on this device.

## 8. Image library and stats

- **Library** organizes frames by session/target with a frame viewer (stretch presets + manual),
  auto-rating with HFR drift, bulk operations, and **Resume Target** to pick up where a previous
  night stopped. A session that was guided shows the polar alignment left after Align in its
  header (**PA ≥ 48″**); hover it for every measurement that night.
  In Simple Mode, Resume Target opens Plan with the same target, for you to set the filters and
  frames, and **Capture Calibration Frames** opens Calibration on that night.
  **Delete all files**, in the same ⋯ menu beside a session, deletes every file of that session from
  the rig's disk. It first asks, with the number of files and the targets in it. It can't be undone.
  Files on a drive that is not connected stay on it.
- **Sky Album** collects the objects you have imaged as cards, from the Messier, Caldwell, RCW, NGC,
  IC and Sharpless catalogues. It is in the bottom bar of Standard and in the menu of Simple
  Mode. Open a card and **Image this** plans that object: Standard asks for the plan and adds it
  to the sequence.
- **Stats** sums up what you have imaged: your total hours, a calendar of your nights, your best
  frames, and your records and badges. It looks the same in Simple and in Standard.

## 9. Health, diagnostics, and when things go wrong

The **health pill** at the top of the **Live** tab aggregates open diagnostics (green/amber/red) and
survives reconnects — tap it for the panel with each issue, what the daemon did about it, and the
recommended action. An issue that was open before you opened the app is in the panel too. In Simple Mode the same panel is in the bell's list. Ara tells you about a critical fault. What it does when the
guider is lost or the drive is nearly full is set in **Settings → Unattended running → When to stop**.

**Settings that Ara does not act on yet.** They stay in their place, cannot be changed and say so. Your profile
keeps what it holds.

- **Pause on critical** and **Abort on critical** (Unattended running → When something breaks). If your profile
  has one of them, you can go back to **Notify only**.
- **Skip target if recovery fails** (Unattended running → When to stop). To skip a target when the guider is
  lost, choose **Skip target** under **On guider lost**.
- **Sequence complete**, **Autofocus failed** and **Plate solve failed** (Your night → Notifications): these
  switches send no message.
- **Method** (Imaging → Autofocus): Ara picks the curve itself.
- **After filter change** (Imaging → Autofocus): in a plan, the triggers for temperature, HFR drift and hours
  refocus, and **Keep focus sharp** sets those three. In the plan editor, the **Autofocus After Filter Change**
  trigger does work: add it to a plan of your own. The review page of the setup wizard does not show this setting.
- **Abort sequence if AF fails** (Imaging → Autofocus): when autofocus fails again and again, Ara pauses the
  plan and waits for you.
- **Date separator** (Your night → Files & headers): the file name template decides where the date goes.

**Filter for AF** (**AF filter** in Simple Mode) is the filter that Ara measures focus offsets against. Autofocus
does not switch to it: it focuses through the filter that is in place.

To report a bug, open Settings → **Logs & bug report** (Settings → Rig → **Logs & bug report** in Simple Mode).
**Prepare & download** makes a ZIP file with the logs and your profile. Your private details stay out unless you choose
"Include everything". Then fill in the [bug report form](https://github.com/open-astro/openastro-ara/issues/new?template=bug_report.yml)
and add the file. The form is public.

If Ara on the rig hangs, restart it from the app: Settings → **Logs & bug report** → *Server maintenance*
(in Simple Mode, press **All settings** first). This restarts Ara Server, not the rig's computer.

- **Restart now…** asks first. It does not wait: a running plan or exposure stops.
- **Restart when idle** restarts at once if nothing runs. If something runs, the restart waits for its end:
  a plan (also a paused one), polar alignment, centering, an exposure, guiding, a slew, an update or other
  work. The card then reads *Restarts when the rig is idle*, also when another device asked for it, and
  **Cancel** takes the restart back. A mount that only tracks does not hold the restart. Guiding that you
  left on does, and so do a picture that the disk never finishes saving and a connected mount that does not
  say whether it moves. Stop the guiding, check the disk or the mount, or press **Restart now…**.

## 10. Backups

Settings → Storage: the daemon snapshots your configuration (profile + sequences) **and your
image library's records** (the frames catalog — sessions, frame metadata, ratings; never the
FITS files themselves, which back up via drive clone) as zip backups, keeps the newest N
(default 20), and restores atomically — including **from another daemon on your LAN** by URL,
verified by checksum before anything touches live config. Take a backup before big
reconfigurations; restore is a two-click undo. Restoring the frame catalog is a separate
opt-in checkbox: it rolls the library's records back to the snapshot, so frames captured since
then disappear from the library (their files stay on disk, and the startup scan can
re-register them).

**Real-time frame mirroring (§44)** — stream every newly-captured FITS to one desktop as the
night runs: enable **Settings → Your night → Storage → "Stream new frames to this device"**, pick a
backup folder, and each frame is pulled, SHA-256-verified, and filed under
`<server>/<session>/` within seconds of capture. If the imaging drive dies overnight, everything
already pulled is safe on the desktop — the worst case is losing the single in-flight exposure.
One desktop streams at a time (the panel tells you who holds the slot); a crashed desktop
resumes where it left off, and transfers pause while an exposure is downloading from the camera.

---

### Cheat sheet

| I want to… | Go to |
|---|---|
| ask for help or report a bug | the **?** in Standard's bottom bar, or Settings › Rig in Simple Mode |
| check the rig before bed | Checklist → Before you sleep, or Settings › Rig → Before you sleep in Simple Mode |
| see a device's driver and firmware | the device's button in the top bar, or Settings → the device in Simple Mode |
| find any setting | ⌘K / Ctrl-K, in both looks |
| open Settings | ⌘, / Ctrl-, in both looks |
| stop the running plan | ⌘. / Ctrl-. twice, in Simple Mode |
| connect gear | top-bar equipment chips |
| pick tonight's target | Planning → Tonight's Sky |
| define the night | Sequence (or import your NINA sequence) |
| shut down or restart the rig's computer | the power button, right of the gear, in both looks |
| restart Ara on the rig, or cancel a restart that waits | Settings → Logs & bug report, behind All settings in Simple Mode |
| check on it from bed | Monitor (phone works — same app) |
| see why the health pill is amber | tap it on the Live tab; in Simple Mode, open the bell |
| morning report | Notifications + Stats |
