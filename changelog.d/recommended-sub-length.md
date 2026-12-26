### Changed
- **New plans start at the recommended exposure length** (planning, #1532): each filter gets its own length, worked out from your telescope, camera, filter and sky. This is so for a plan in Simple Mode, for Plan my night, for the plan chooser and for a rig with no filter to choose. The default exposure is now only the fallback: a long default does not make every sub longer any more. A length that you set, a target in the queue and an imported sequence stay as they are.
- **The plan says why a length is what it is** (planning, #1532): Ara plans subs of 30 s to 10 min and says when one of those limits changed the number. When your telescope or the pixel size of your camera is not set, it uses the default exposure and says so. When the read noise of your camera is not set, the lengths are for a typical camera, and the plan says that too.

### Added
- **A line on the plan for a sub that is too short or too long** (planning, #1532): in Simple Mode under the frames, with Use all to take the recommended length; in Standard above the sequence, with Show to open the step. It needs the read noise of your camera to say that a sub is too short. Start asks nothing.

### Fixed
- **A frame count that you set stays as the night passes** (Simple Mode, #1532): the plan worked it out again each time the hours left of the night changed. Another target, or another length, still gives a new count.
- **No suggested sub over the length that overexposes** (planning, #1532): under a very bright sky the plan could go over that limit.
