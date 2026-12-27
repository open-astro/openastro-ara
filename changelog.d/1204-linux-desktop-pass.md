### Fixed (Linux)

- **An alarm no longer closes the app on a computer without GStreamer's plugins.** The alarm stays on the screen and says why it makes no sound and what to install. Settings → Notifications says so too, before an alarm has to ring. (#1204)
- **Closing the app on a computer with an NVIDIA card no longer brings up a crash report.** The part that draws the sky crashed in NVIDIA's driver when it was told to stop. Ara now ends it at once. (#1204)
