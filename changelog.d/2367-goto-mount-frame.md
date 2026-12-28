### Breaking changes
- **A GoTo by numbers is always JNow** (mount, #2367): the numbers typed in Standard's mount panel, or sent to `/equipment/telescope/slew` without `epoch`, are now read as JNow (the coordinates of today's sky). A mount that counts in J2000 took them as J2000 before. A mount that counts in JNow sees no change. **After upgrading:** if your mount counts in J2000, type J2000 numbers in Planning instead of the mount panel, and add `"epoch": "J2000"` to a script that sends them.

### Fixed (mount)
- **Go to lands on the target on every mount** (#2367): a Go to from the sky map, the mount panel or the Guiding step reached a mount that counts in J2000 about a third of a degree off. Ara now converts it to the coordinates your mount uses, as it does for a plan. When the mount has not said which ones it uses, Ara says so and does not move it. The mount panel names the coordinates it takes.
- **The sky map says why a GoTo was refused** (Standard, #2367): every refusal was shown as "a sequence run is in progress" with "Slew anyway", which could not help. Now only a running plan offers that; for anything else the page shows the reason.
