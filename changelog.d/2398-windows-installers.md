### Added

- **Windows installers for the app** (#2398): one for x64 and one for ARM64 computers. They need no admin rights, make a Start menu entry and bring what Ara needs from Microsoft (the Visual C++ runtime, and WebView2 for the sky map when it is missing). The uninstaller keeps your settings. They are not on the releases page yet: `packaging/client/windows/build.ps1` makes them.
