### Fixed (Linux)

- **An alarm no longer closes the app on a computer without GStreamer's plugins.** The alarm stays on the screen and says why it makes no sound and what to install. Settings → Notifications says so too, before an alarm has to ring. (#1204)
- **When the app closes, Ara now ends the part that draws the sky at once.** On a computer with an NVIDIA card that part crashed in the driver when it was told to stop, and the desktop showed a crash report. (#1204)
