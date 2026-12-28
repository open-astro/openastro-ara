### Fixed (safety)
- **A plan paused for a lost device stays paused when the sky turned unsafe meanwhile** (#2368): when the camera, the mount, the guider or the guide camera is back, the plan no longer goes on by itself under a bad sky or with the mount in its park. This also holds when it was safe again before the device was back. A notice says that the device is back and that the plan waits because of the sky. A second one comes when it is safe again. Ara does not unpark or move the mount for it: get the rig ready, then press Resume. A plan that the bad weather itself paused still goes on by itself, if auto-resume is on. With "take no action" for unsafe conditions nothing changes.
- **Guiding is not started again on a mount the bad weather parked** (#2368): when the guider was lost while it guided and is back after the sky turned unsafe, Ara leaves guiding off until you press Resume.
- **The notice about a guider that is back no longer says "Guiding restored" when guiding was off** (#2368): it says "Guider back".

### Breaking changes
- **A plan that waited for a lost device can now need your Resume** (safety, #2368): it used to go on by itself when the device was back, whatever the sky had done. **After upgrading:** when the conditions turned unsafe during the wait, open the dome, unpark the mount and press Resume.
