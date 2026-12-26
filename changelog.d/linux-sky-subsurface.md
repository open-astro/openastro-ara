### Fixed (Linux client)
- **The sky shows again on Linux** (#1204): since the update to Flutter 3.50 the planetarium was blank, because Flutter draws on a Wayland layer of its own that covered it. The sky now has its own layer above Flutter's.

### Fixed (docs)
- **The Linux build steps name the GStreamer packages** (#1204): `docs/RUNNING.md` left out `libgstreamer1.0-dev` and `libgstreamer-plugins-base1.0-dev`, which the safety alarm needs, so a build on a clean machine stopped at CMake.
