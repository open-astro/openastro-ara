### Fixed (equipment)
- **A plan sees the dome shutter as soon as it has moved**: when a regular reading was under way as the shutter opened or closed, the step of the plan saw the old shutter state and failed. The plan now sees the shutter, the dome angle, park and home as soon as the command is done.
- **A frame taken after a filter change carries the right filter**: a regular reading from before the change could bring the old filter back for up to 2 seconds, and a frame taken then got its name. The old reading is now dropped.
- **The rotator shows its new angle as soon as a move of a plan ends**: it could show the old angle for a moment.
- **The focuser shows its state after a stop and after a refused move**: a stop now asks for a new reading at once. When the driver refuses a move with backlash steps, the focuser no longer looks busy until the next regular reading.
- **A plan can turn the dome to due north**: a dome that stopped just on the other side of north (359.9° for 0.1°) counted as not there yet, so the step waited for minutes and then failed.
