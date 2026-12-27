### Fixed (meridian flip)

- **A plan held across the meridian now flips when it goes on** (#1134): some mounts (iOptron and ZWO on AlpacaBridge) report the other pier side as soon as the target crosses the meridian, even though they did not move. A plan that was paused at that time, or waited for the guider, went on without its flip. Ara now remembers the side the mount is really on and flips before the next frame, also after a wait of more than an hour.
- **A good flip is no longer called a failure when the mount is slow to report its new side** (#1134): Ara looks again for about 15 seconds before it parks the mount and pauses the plan.
