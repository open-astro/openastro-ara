### Changed

- **Client toolchain moved to Flutter 3.50.3.** Flutter's generated localization file now lists the `material_ui` translation delegates itself, so the app uses that list and its own copy of it is gone. The weekly Flutter check regenerates that file with each new Flutter version. CI moves to `flutter-action` v2.24.0, because the Windows build machines no longer have `unzip` and could not install a Flutter version that was not cached.
