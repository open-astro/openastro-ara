# Running OpenAstro Ara from source

This guide covers building and running the two pieces of ARA — the headless daemon
(`OpenAstroAra.Server`) and the Flutter desktop client (`client/openastroara_client`) —
from a source checkout on **Linux, macOS, and Windows**, for development and testing.

For installing a released build on a Raspberry Pi (the production deployment target),
see [`DEPLOY.md`](DEPLOY.md) instead.

---

## Prerequisites (all platforms)

| Tool | Version | Notes |
|---|---|---|
| .NET SDK | **11.0.101+** | Pinned in `global.json` (`rollForward: latestFeature`); the projects target net10.0, so running tests or the daemon also needs the .NET 10 runtime |
| Flutter | **exactly the version in `client/openastroara_client/.flutter-version`** | That file is the source of truth and moves weekly (see "How the pin gets updated"); `pubspec.yaml` constrains to that minor, so a newer Flutter fails `flutter pub get` |
| CFITSIO | any recent | Native library the daemon loads at runtime to write FITS files — per-OS install below |

### Installing Flutter at the exact pinned version

The simplest way to get a version-exact Flutter on any OS is a git clone of the
tagged release (the official installers track "latest stable", which will drift
past the pin):

```bash
# Linux / macOS
git clone https://github.com/flutter/flutter.git \
  -b "$(cat client/openastroara_client/.flutter-version)" ~/development/flutter
echo 'export PATH="$HOME/development/flutter/bin:$PATH"' >> ~/.bashrc   # or ~/.zshrc
```

```powershell
# Windows — use a short path WITHOUT spaces (not under Program Files)
# Read the pinned version from client\openastroara_client\.flutter-version first
$ver = (Get-Content client\openastroara_client\.flutter-version).Trim()
git clone https://github.com/flutter/flutter.git -b $ver C:\development\flutter
# Then add C:\development\flutter\bin to your user Path:
# Start → "environment variables" → Environment Variables… → Path → Edit → New
```

**Open a new terminal after editing PATH** — it only refreshes in new sessions
(`flutter: command not found` almost always means PATH wasn't set or the terminal
wasn't reopened). The first `flutter --version` downloads the bundled Dart SDK;
give it a minute. It must report the version in `.flutter-version`, on `channel stable`. Then run
`flutter doctor` and fix anything red for your platform's desktop toolchain.

### How the pin gets updated

You don't have to watch the Flutter release feed.
`.github/workflows/check-flutter.yml` runs weekly (Mondays 08:00 UTC) and opens
a `dependencies`-labelled PR when stable moves within the same major series,
bumping `.flutter-version` and the `pubspec.yaml` constraints together. It runs
`flutter analyze` + `flutter test` against the new SDK *before* opening the PR,
so a release that breaks the client shows up as a failed scheduled run rather
than a green-looking PR.

Major bumps (3.x → 4.x) are deliberately not automated — the workflow reports
one and stops.

To check by hand, or to see what a bump would change:

```bash
python3 scripts/check-flutter-release.py --check   # compare pin vs stable
python3 scripts/check-flutter-release.py --apply   # rewrite both pin files
```

After `--apply`, re-run `flutter pub get` and
`python3 scripts/generate-3rd-party-licenses.py` — the notices ship in the
`.deb` and their freshness gate fails CI if a dependency moved.

---

## 1. Run the daemon

The daemon is the same on every OS:

```bash
ASPNETCORE_ENVIRONMENT=Development dotnet run --project OpenAstroAra.Server
curl http://localhost:5555/healthz   # → "ok"
```

- It is a **headless JSON API** — browsing `http://localhost:5555` shows nothing;
  that's correct. A Scalar API browser is served at `/api/reference`.
- Default port **5555** (override with `OPENASTROARA_PORT`).
- Profile/state directory resolution: `OPENASTROARA_PROFILE_DIR` env var →
  `/var/lib/openastroara` (if it exists — the systemd install) →
  `~/.local/share/openastroara`. For a throwaway dev profile:
  `OPENASTROARA_PROFILE_DIR=/tmp/ara dotnet run --project OpenAstroAra.Server`.
- No auth — the daemon assumes a trusted LAN (playbook §67).
- **Synthetic sky (Development only).** The Alpaca camera simulator renders noise, so the
  focus instruments (Checklist → Smart Focus) cannot be seen working against it. With
  `OPENASTROARA_SYNTHETIC_SKY=best=24600,hfr=1.4,scale=350` (all three keys optional) the
  daemon renders a star field in place of camera frames: autofocus probes blur with the
  simulator focuser's distance from `best`, and the guide-camera focus loop draws from a field
  whose focus drifts through best and back. The real detector, fit, confirmation frame and
  rendering run on them. Ignored outside `ASPNETCORE_ENVIRONMENT=Development`; a loud warning
  is logged at startup. Needs the simulators' focuser connected.
  With the synthetic sky on, the by-hand rotation readout (Plan → **Rotate camera**) reads its
  "solved" position angle from `<profile dir>/synthetic-position-angle` (one number, degrees) on
  every solve instead of plate-solving — edit the file to stand in for turning the camera.
  The Bahtinov mask readout (Checklist → Smart Focus → Main telescope → Bahtinov mask) sees one
  bright mask star whose central spike sits 2.5 px off the X per pixel of HFR growth, zero at
  `best` — move the simulator focuser to watch the offset follow.
- The solution builds with `TreatWarningsAsErrors=true` + `AnalysisMode=All`. If your
  local SDK surfaces analyzer warnings that block `dotnet run`, append
  `-p:TreatWarningsAsErrors=false` — a run-time-only relaxation that touches no files.

### CFITSIO per OS

The build doesn't need CFITSIO, but the capture path resolves it at runtime. The
server loads it at boot and logs either `CFITSIO loaded from …` or `Cannot load
libcfitsio` with an install hint (a capture's `DllNotFoundException: 'cfitsio'` means
the same thing). `OPENASTROARA_CFITSIO_PATH=/full/path/to/the/library` is tried
before the default search, for a library outside the loader path.

- **Linux:** `sudo apt-get install libcfitsio10` (Debian/Ubuntu). The runtime package is
  enough: the server resolves the versioned `libcfitsio.so.10` itself, so a dev box matches
  the SBC. `libcfitsio-dev` also works.
- **macOS (Apple Silicon):** `brew install cfitsio`. The `CopyLibCfitsioMacOS`
  post-build target in `OpenAstroAra.Server.csproj` copies the dylib into the app's
  native runtime dir on every macOS build — needed because the .NET loader doesn't
  search `/opt/homebrew/lib` and SIP strips `DYLD_*` vars. Just build after
  brew-installing and it works.
- **macOS (Intel):** the auto-copy target is Arm64-gated, so copy the dylib by hand
  after `brew install cfitsio` (Homebrew lives at `/usr/local` on Intel, and the
  loader probes the `osx-x64` runtime dir):

  ```bash
  BIN=OpenAstroAra.Server/bin/Debug/net10.0/runtimes/osx-x64/native   # or bin/Release/…
  mkdir -p "$BIN"
  cp -L /usr/local/lib/libcfitsio.dylib "$BIN/libcfitsio.dylib"
  ```

  Re-copy after a clean build (a clean wipes `bin/`).
- **Windows:** untested — the deployment target is ARM64 Linux and daemon development
  happens on Linux/macOS. The client runs fine on Windows (below); if you want the
  daemon on the same machine, run it under WSL2 using the Linux steps, or put
  `cfitsio.dll` (e.g. `vcpkg install cfitsio`) next to the built server binary and
  report how it goes.

---


### Astrometry natives (ERFA + SuperNOVAS)

The cross-epoch transforms, rise/set bodies and Julian-date helpers P/Invoke two
C libraries, `liberfa` ([ERFA](https://github.com/liberfa/erfa), the maintained
BSD fork of IAU SOFA) and `libsupernovas`
([SuperNOVAS](https://github.com/Smithsonian/SuperNOVAS), the maintained fork of
NOVAS C 3.1). Their sources are git submodules under `third_party/`, pinned to a
release and bumped by Dependabot, so clone with `--recurse-submodules` or run
`git submodule update --init` once; a build on an empty `third_party/` stops with
that instruction. The libraries are not checked in. On Linux and macOS
`dotnet build` builds them (once, into
`OpenAstroAra.Astrometry/obj/…/natives/`, rebuilt only when a submodule source or
`scripts/build-astrometry-natives.sh` changes) and copies them next to every
binary that needs them, the daemon's and the test suite's, the same way the JPL
ephemeris is copied; a `dotnet clean` followed by a build brings them back. The
daemon logs `Astrometry natives loaded` or an `Astrometry natives incomplete`
warning in its first lines.

Needs a C compiler (`cc`): Xcode command-line tools on macOS, `build-essential` on
Debian/Ubuntu. Without one the build still succeeds but prints
`ERFA/SuperNOVAS astrometry natives were not built (no C compiler?)`, the daemon runs
with untransformed coordinates, and the astrometry tests fail or
self-ignore; install a compiler and build again.

The publish directory is different: the build-staged libraries are for the host
and are never published. CI cross-compiles the pair for linux-arm64 into the
publish directory after `dotnet publish`, so the Docker image and the `.deb` ship
arm64 natives, and `packaging/build-deb.sh` refuses a publish tree without them
(for a hand-rolled publish, run `CC=aarch64-linux-gnu-gcc
scripts/build-astrometry-natives.sh <publish-dir>` yourself). The same goes for the
bundled `astap_cli` plate solver: `scripts/build-astap-cli.sh <publish-dir>` compiles it
from the `third_party/astap` submodule with Free Pascal, which has no cross units, so run
it on an arm64 box or in an arm64 container. Windows is not a daemon target and has no
build for them.

## 2. Run the client

Common first step on every OS:

```bash
cd client/openastroara_client
flutter pub get
```

### Linux

Install the desktop toolchain + the libraries the runner links against (same list CI uses):

```bash
sudo apt-get install -y git curl unzip xz-utils \
  clang cmake ninja-build pkg-config \
  libgtk-3-dev libwebkit2gtk-4.1-dev \
  libsecret-1-dev libjsoncpp-dev \
  libgstreamer1.0-dev libgstreamer-plugins-base1.0-dev
flutter config --enable-linux-desktop
flutter run -d linux            # dev
flutter build linux --release   # ships from build/linux/x64/release/bundle/
```

- `libwebkit2gtk-4.1-dev` is the **WebKitGTK engine the §36 planetarium renders in**
  (the client uses each platform's native webview — there is no bundled Chromium/CEF).
- `libsecret-1-dev` + `libjsoncpp-dev` are required by the `flutter_secure_storage_linux`
  plugin — without them the build fails at CMake configure. The plugin is in the app
  for the other platforms: on Linux Ara never asks the password store (Secret Service).
- `libgstreamer1.0-dev` + `libgstreamer-plugins-base1.0-dev` are required by the
  `audioplayers_linux` plugin (the safety alarm), at CMake configure too.
- **Runtime packages** for running a built bundle on another machine, per
  supported family (Ubuntu/Kubuntu 24.04, Fedora KDE, Arch). Ara's own Linux
  packages (next point) ask for exactly these: the rows marked "(optional)" as
  recommended, the others as needed.

  | Need | Debian/Ubuntu | Fedora | Arch |
  |---|---|---|---|
  | WebKitGTK 4.1 (planetarium) | `libwebkit2gtk-4.1-0` | `webkit2gtk4.1` | `webkit2gtk-4.1` |
  | GTK3 | `libgtk-3-0t64` | `gtk3` | `gtk3` |
  | Safety-alarm audio | `gstreamer1.0-plugins-{base,good}`, `gstreamer1.0-pipewire` | `gstreamer1-plugins-{base,good}`, `pipewire-gstreamer` | `gst-plugins-{base,good}`, `gst-plugin-pipewire` |
  | Secret library (linked to; no Secret Service needed) | `libsecret-1-0` | `libsecret` | `libsecret` |
  | File picker (optional) | `xdg-desktop-portal` + `-gnome`/`-kde`/`-gtk` | same | same |
  | GPS via GeoClue (optional) | `geoclue-2.0` | `geoclue2` | `geoclue` |

  Serial GPS needs the user in `dialout` (Debian, Fedora) or `uucp` (Arch).
  Minimal wlroots desktops (sway, Hyprland) lack a FileChooser portal unless
  installed. They also lack a Secret Service (`gnome-keyring`, KWallet). Ara needs
  none: it keeps no password and no server address, and looks for the server on
  the network at each start.

  CI reads this table (#1202, #1203). On each client pull request it makes the
  packages, installs each one in a clean container of its family and starts the app
  there: `ubuntu:24.04`, a Fedora release and a dated Arch image with the Arch
  packages of that date. The images are named in `scripts/linux-smoke-all.sh`, with
  how to raise them. Each container gets the needed packages of its column only, without
  the optional rows and without what a package only recommends, and no Secret Service.
  CI also checks that an error a plugin catches can't end the app:
  `linux/runner/CMakeLists.txt` says why `libgcc_s` is linked first. A name that the
  package manager does not know is a red check, and so is a missing package that the
  app can't start without, or one of GStreamer that the safety alarm needs. The
  optional ones are only looked up, so CI does not notice when one of them is missing
  from the table, nor when another package in the table brings the missing one along
  (GTK3).
  How a cell is read is at the top of `scripts/linux-runtime-packages.py`. To
  run the same on an x86-64 computer with Docker:

  ```bash
  bundle=client/openastroara_client/build/linux/x64/release/bundle
  (cd client/openastroara_client && flutter build linux --release)
  packaging/client/build.sh "$bundle" dist
  (cd client/openastroara_client && flutter build linux --release --dart-define=ARA_SMOKE=true)
  scripts/linux-smoke.sh debian ubuntu:24.04 "$bundle" dist
  ```

  `scripts/linux-smoke-all.sh "$bundle" dist` tries all three at the same time.

  CI never draws with a graphics card: GitHub's ordinary runners have none, and
  the ones it rents out have an NVIDIA card, which takes the separate path
  described below. Check a change to that path on a real desktop (#1204).

  The second build knows one more argument, `--smoke-planning`, which opens Planning
  over a made-up site with no rig. With `--smoke-alarm` too, the safety alarm comes up
  at once and rings after its delay: CI does that with GStreamer's plugins hidden, and
  the app has to stay up. An ordinary build contains neither.
- **Packages** (#1203): `packaging/client/build.sh <release bundle> <folder>` packs
  your release build as a tarball, a `.deb`, a `.rpm` and an Arch package. Ara
  publishes only the tarball ([INSTALL_APP.md](INSTALL_APP.md)). To install a package
  that you made, with what it needs:

  ```bash
  sudo apt install ./dist/openastroara-client_*.deb          # Ubuntu, Kubuntu
  sudo dnf install ./dist/openastroara-client-*.rpm          # Fedora
  sudo pacman -U dist/openastroara-client-*.pkg.tar.zst      # Arch
  ```

  The app goes to `/opt/openastroara-client`, with an entry in the menu and the
  command `openastroara`. Pacman does not install the optional packages by itself.
- **Wayland only** (#1201, #1204): the runner restricts GDK to the Wayland
  backend and exits with "OpenAstro Ara needs a Wayland session" when
  `WAYLAND_DISPLAY` is unset. Run the bundle as is; do not set
  `GDK_BACKEND=x11`, and log into a Wayland session (GNOME, KDE Plasma) if you
  are on X11. The runner prints one `planetarium_overlay:` line per
  decision it makes **on stderr** (GLib messages never go to stdout; under
  systemd they land in the journal), so a blank Planning tab is diagnosable
  from the terminal. CI looks for the first two, and for two of the
  reasons (`scripts/check-linux-smoke.py`):
  - `planetarium_overlay: Wayland display, using a subsurface` — the
    expected line on Wayland. It appears at launch: the sky page loads under
    the launch screens.
  - `planetarium_overlay: <reason>, setting WEBKIT_DISABLE_DMABUF_RENDERER=1` —
    WebKit's DMABUF renderer would fail, so it uses the shared-memory renderer
    instead. Harmless. `<reason>` is one of: `no DRM render node is present`
    (headless containers, GPU-less VMs), `a previous run's WebKit process
    crashed in the DMABUF renderer` (see below), `no DRM render node can back a
    GBM buffer` (VMware/virtio without 3D), `libgbm.so.1 is not loadable`
    (minimal install), or `the GBM probe did not complete` (the driver crashed
    or hung while probing, or the probe could not be forked). Setting
    `WEBKIT_DISABLE_DMABUF_RENDERER` yourself skips the probe either way. CI
    tries an empty `/dev/dri`, a card that refuses the buffer, and that card with
    the variable set by hand.
  - `planetarium_overlay: the proprietary NVIDIA driver is in use, setting
    __NV_DISABLE_EXPLICIT_SYNC=1 (DMABUF renderer kept, compositing forced)` —
    NVIDIA's EGL arms Wayland explicit sync on GTK's surface, GTK3 commits
    without an acquire point, the compositor disconnects the client and
    WebKit's web process dies in the driver. With explicit sync off the DMABUF
    renderer works. WebKitGTK also rates this driver "hardware acceleration:
    never", so the runner sets `WEBKIT_FORCE_DMABUF_RENDERER=1` and
    `WEBKIT_FORCE_COMPOSITING_MODE=1` for the GPU path (WebKit ~5 % instead of
    ~90 %). Any of the three variables set by you is left alone.
  - `planetarium_overlay: WebKit web process crashed ...` — WebKit's renderer
    process died under the planetarium (a driver bug reachable from WebGL). The
    runner reloads the page once and, if the DMABUF renderer was active, writes
    `~/.config/openastroara/webkit-no-dmabuf` so every later launch starts on
    the shm renderer. Delete that file to retry DMABUF after a driver update.
  - `planetarium_overlay: ARA_SKY_LIMITS=0, the sky draws at full detail` —
    you set that variable: see the next point.
  - **The sky on an NVIDIA card at 4K:** a sky of more than 4.5 million pixels
    is drawn with about 4 million and at 30 frames a second at the most, and
    then scaled up, so its stars are a little soft. The same limits hold for
    the shared-memory renderer. They come from a time when every sky frame made
    GTK3 read Flutter's frame back on the UI thread (2026-10-05: about 55 ms at
    6144x3348). The sky has a Wayland subsurface of its own now, which ends
    that, so on NVIDIA the limits may no longer be needed. Nobody has measured
    it on a card yet (#1204). To compare, start the app twice, open
    Planning with the window maximised and drag the sky for ten seconds:

    ```bash
    ARA_OVERLAY_DEBUG=1 openastroara                    # as it is
    ARA_OVERLAY_DEBUG=1 ARA_SKY_LIMITS=0 openastroara   # without the limits
    ```

    Once a second it prints `planetarium_overlay: sky 29.8 frames/s, paint
    3.1 ms average, 5.0 ms longest`: how many sky frames GTK put on the screen
    and how long each held up the rest of the app. If the second start is as
    smooth and its paint time is about the same, the limits can go. Report both
    with the card, the driver, the screen's size and its scale. `ARA_SKY_LIMITS`
    knows only `0`; it is for this comparison and no setting to keep.
  - **NVIDIA, other known limits:** should a driver update bring the crash back,
    the runner falls to the shm renderer on the next launch (marker above), where
    4K manages only a few frames per second. With fractional desktop scaling
    (e.g. KDE at 125 %) GTK3 only scales by integers, so the app renders at 2x
    and a 4K display costs 7680x4320 pixels per frame. If Planning is slow on
    such a system, use 100 % scaling or a smaller Ara window. Both are
    driver/WebKitGTK behaviour outside the app (tracked in #1204).
  - **Closing the app on an NVIDIA card:** a WebKitWebProcess that exits by
    itself segfaults inside `libnvidia-eglcore` during its EGL teardown, and the
    desktop shows a crash report. So Ara ends that process outright when it
    closes: by the window, a quit, SIGTERM or SIGINT. If the app itself is
    killed (`kill -9`) or loses its screen, the report can still come; it is
    harmless.
- **A silent alarm** (#1204): before the first sound Ara asks GStreamer for what an
  alarm needs. If something is missing, the alarm still comes up and says why it
  makes no sound; so does Settings → Notifications, under the alarm tone. On stderr:
  - `alarm_sound: GStreamer can't make <element>, so alarms are silent. Install its
    "<base or good>" plugins.` — see the packages above. Ara looks again at the next
    alarm, so it needs no restart.
  - `alarm_sound: no sound output found, so alarms are silent.` — there is no sound
    card, or no PipeWire or PulseAudio runs.
  - `alarm_sound: the sound server does not answer, so alarms are silent until it
    does.` — Ara waits 3 s for PipeWire or PulseAudio and then shows the same text as
    without a sound output. It keeps asking while the alarm stands, so a slow sound
    server still gives the sound. If the message comes back at each alarm, restart
    the sound server.
- **Taskbar icon on Wayland:** compositors resolve the icon from the app id via
  an installed `org.openastro.openastroara.desktop`, not from the window, so an
  unpacked bundle shows a generic icon until you register it once per user:
  `linux/install-desktop-entry.sh [path/to/bundle]` (copies the entry and the
  hicolor icons from the bundle's `share/` into `~/.local/share`, with `Exec`
  pointing at that bundle). The first time, if `~/.local/share/icons` did not
  exist yet, the running desktop has cached the miss (Plasma's panel and KWin's
  alt-tab switcher each keep their own): log out and back in once. Packaged
  installs ship the same files under `/usr/share`.
- After launching, open the Planning tab and check the planetarium actually draws
  stars/atmosphere. If the sky is blank/black and there is **no**
  `WEBKIT_DISABLE_DMABUF_RENDERER` line on stderr, the probe passed but WebKit's
  DMABUF renderer may still be failing on your driver (hybrid-GPU laptops:
  the probe passes if any render node works, WebKit uses the display's): launch
  once with
  `WEBKIT_DISABLE_DMABUF_RENDERER=1` set by hand. Sky back → report your GPU and
  driver so the probe can learn the case; still blank → a WebGL2 gap in your
  WebKitGTK build. If the line **is** present, the runner already disabled
  DMABUF, so setting it again changes nothing: report the `<reason>` with your
  WebKitGTK version.
- **Framing photographs:** DSS2 target imagery is fetched through the local
  Stellarium server and cached under the platform application-support directory
  (`stellarium-dss2`; on Linux
  `~/.local/share/org.openastro.openastroara/stellarium-dss2`, unless that app
  directory does not exist yet and the older executable-name directory
  `~/.local/share/openastroara` does, e.g. beside a dev daemon profile:
  `path_provider_linux` then uses that one, so the cache lands at `~/.local/share/openastroara/stellarium-dss2`). Open Planning,
  select a target, and zoom while online; those requested HiPS tiles then remain
  available when the computer joins the SBC-only hotspot. The frame outline,
  coordinates, and vector objects always work offline. A tile never viewed
  online cannot appear without internet or a separately staged cache. This is a
  client-only cache; the SBC needs no DSS service or Internet route. It caps
  itself at 512 MB (the tiles fetched longest ago are evicted first once it is
  over; the survey manifest, the Allsky previews and the order ≤ 3 tiles an
  offline launch needs are never evicted), orphaned `*.part-*` temp files are swept at launch, and
  Settings → Storage → "Sky photos (this computer)" shows its size with a
  Clean cache button. Deleting the folder by hand while the app is closed is
  equally safe.

### macOS

Full Xcode (not just Command Line Tools). CocoaPods is not needed: the client's native plugins come through Swift Package Manager.
First-time Xcode setup needs both:

```bash
sudo xcodebuild -license          # interactive; type "agree"
sudo xcodebuild -runFirstLaunch   # installs CoreSimulator.framework
```

Then:

```bash
flutter run -d macos   # foreground only — a backgrounded `flutter run` exits and kills the app
```

For a session that outlives the terminal, build once and launch the `.app` detached:

```bash
flutter build macos --debug
open "build/macos/Build/Products/Debug/OpenAstro Ara.app"
```

**macOS Local Network gotcha:** an app launched with `open` (or from Finder) is its
own privacy principal, so macOS asks for **Local Network** access on its first mDNS
query and refuses multicast (`No route to host` on `0.0.0.0:5353`) until you allow
it — the discovered-servers list stays empty. An app launched from a terminal
(`flutter run`, or the binary inside the `.app`) inherits the terminal's grant, which
is why the same build behaves differently. The connect screen shows a banner when
this is happening; allow the app in System Settings → Privacy & Security → Local
Network and tap ⟳, or use manual entry: host `localhost`, port `5555`.

### Windows

Install Visual Studio 2022 with the **Desktop development with C++** workload
(the standard Flutter Windows requirement — `flutter doctor` verifies it; the lighter
"Build Tools for Visual Studio 2022" with the same workload also works). Then:

```powershell
flutter config --enable-windows-desktop
flutter run -d windows            # dev
flutter build windows --release   # ships from build/windows/x64/runner/Release/
```

On a Windows computer with an ARM64 processor the build is for ARM64 and ships from
`build/windows/arm64/runner/Release/`. It also needs the Visual Studio component **C++ ATL for
latest build tools (ARM64/ARM64EC)**.

The planetarium renders through the **Edge WebView2** runtime, preinstalled on
Windows 11. If a run complains it's missing (some Windows 10 / stripped images),
install the "Evergreen Standalone Installer" from
<https://developer.microsoft.com/microsoft-edge/webview2/>. The installer below does that by itself.

**Installer** (#2398): `packaging/client/windows/build.ps1` makes one from a release build, for the
same kind of processor. It needs Python and [Inno Setup 6](https://jrsoftware.org/isinfo.php)
(`winget install JRSoftware.InnoSetup`):

```powershell
powershell -ExecutionPolicy Bypass -File packaging\client\windows\build.ps1 client\openastroara_client\build\windows\x64\runner\Release dist
```

It installs for one person in `%LOCALAPPDATA%\Programs\OpenAstro Ara`, without admin rights. It
brings the Visual C++ runtime, and gets WebView2 from Microsoft when the computer has none (that
needs the internet). The uninstaller keeps the settings. CI makes the x64 and the ARM64 installer
on each client pull request, installs each on a runner of its kind, sees that the app stays up
(`try.ps1` in the same folder) and throws them away.

---

## 3. Connect the client to the daemon

On Linux and Windows the client should auto-discover a daemon on the same LAN via
mDNS (`_openastroara._tcp.local`). Anywhere discovery doesn't fire (macOS debug
builds, VPNs, multicast-hostile networks), enter the host and port manually on the
first-run screen.

### Same machine

Manual entry: host `localhost`, port `5555`.

### Daemon on a different machine (e.g. daemon on a Mac, client on Linux/Windows)

Both machines must be on the same LAN. A discovered row already carries the daemon's
numeric LAN IP (never its `.local` mDNS name), so tapping it is fine. If nothing is
discovered, use **manual entry with the daemon machine's IP address**:

1. Find the daemon machine's LAN IP (macOS: `ipconfig getifaddr en0`; Linux:
   `hostname -I`; Windows: `ipconfig`).
2. Sanity-check reachability from the *client* machine first:

   ```bash
   curl http://<daemon-ip>:5555/api/v1/server/info   # must return JSON
   ```

   No JSON = a network/firewall issue (or the daemon IP changed), not a client problem.
3. Enter that IP + port `5555` on the first-run screen and save.

Equipment chips should turn green within a few seconds of connecting.

No astro hardware on hand? The daemon speaks **ASCOM Alpaca only**, so point it at
the [ASCOM Alpaca OmniSim](https://github.com/ASCOMInitiative/ASCOM.Alpaca.Simulators)
simulators — the same devices the integration tests use
(`scripts/get-alpaca-simulators.sh` fetches the pinned build CI runs against).

### Running the live connect tests against a real rig

The `*ConnectIntegrationTest` fixtures in `OpenAstroAra.Test` run against the OmniSim by
default and skip when none answers. To run them against real gear through AlpacaBridge, set:

| Variable | Meaning |
|---|---|
| `ARA_ALPACA_URL` | The Alpaca server, `http://host:port` (for example `http://openastro.lan:6800`); a path after the port is ignored. Unset: the OmniSim path, unchanged. |
| `ARA_ALPACA_<TYPE>` | Optional device number per type: `CAMERA`, `TELESCOPE`, `FOCUSER`, `FILTERWHEEL`, `ROTATOR`, `SWITCH`, `DOME`, `COVERCALIBRATOR` (flat panel), `OBSERVINGCONDITIONS`, `SAFETYMONITOR`. Unset: the lowest-numbered device of that type. |
| `ARA_ALPACA_ALLOW_MOTION` | `1` also runs the cases that move or switch gear. Off by default. |

The device comes from the server's `configureddevices` list. A fixture whose type the server
does not have skips with a message (a base rig without a rotator skips the rotator tests).

**Motion rule.** Without `ARA_ALPACA_ALLOW_MOTION=1`, only connect, disconnect and read-only
cases run on real gear. Every case that slews, unparks or tracks the mount, moves the focuser,
rotator or filter wheel (a plain wheel connect homes it to slot 0), opens the dome or a cover,
turns a flat light on, or writes a switch output skips and says so. The camera case takes one
short exposure (0.5 s, or the camera's minimum if that is longer) and never touches the cooler.
With the opt-in, stand at the rig: the moves stay small (the mount slews 2° in Dec at the same
RA, the focuser 50 steps and back, the rotator 10° and back), and a switch write flips one port
and puts it back, so unplug anything a switch port powers that must not lose power. The mount
cases unpark the mount and turn tracking on, and leave it that way: park it yourself after the
run. The mount's own slew limits still apply; the tests do not check the horizon.

Base rig (camera, mount, focuser, switch), no motion:

```bash
ARA_ALPACA_URL=http://openastro.lan:6800 dotnet test OpenAstroAra.Test \
  --filter "FullyQualifiedName~CameraConnectIntegrationTest|FullyQualifiedName~TelescopeConnectIntegrationTest|FullyQualifiedName~FocuserConnectIntegrationTest|FullyQualifiedName~SwitchConnectIntegrationTest"
```

`--filter TestCategory=Integration` runs every fixture; the ones the rig lacks skip.
`AlpacaDiscoveryIntegrationTest` stays an OmniSim-only UDP check.

### Running the tests against the real guider program

`LiveGuiderContractTest` runs Ara against the real openastro-guider. It needs no gear and no
OmniSim: its guide camera, mount and main camera are simulated inside the test. It skips unless
`ARA_GUIDER_BIN` names the program: a built `phd2.bin`, or the one in an unpacked package.

```bash
# Debian 13 (trixie), arm64; the package is unpacked, not installed. Its libraries must be there.
dpkg-deb -x openastro-guider_3.1.0_arm64.deb /tmp/guider
ARA_GUIDER_BIN=/tmp/guider/usr/bin/openastro-guider dotnet test OpenAstroAra.Test \
  --filter FullyQualifiedName~LiveGuiderContractTest
```

The test starts the program itself, in a temporary home folder and on free ports (JSON-RPC 4599
to 4998), and always stops it. It never touches a guider that runs already. Nine cases, about 5
minutes: connect, darks, calibrate and guide, dither, change the exposure, and a guided run whose
guider is killed, stopped cleanly or stays away, or whose guide camera is unplugged. A case that
fails prints the end of the guider's log. The test plays systemd's part (a killed guider starts
again after 3 s), so the real service unit still needs a rig.

---

## 4. Troubleshooting (client builds)

- **`flutter pub get` fails with a version error** → wrong Flutter. It must be 3.50.x
  (`flutter --version`); reinstall via the version-exact git clone above.
- **`flutter: command not found` / `not recognized`** → Flutter's `bin` isn't on PATH,
  or the terminal wasn't reopened after editing PATH.
- **Linux build fails copying to `/usr/local/…` with "Permission denied"** → a
  *previous* build aborted mid-configure (usually a missing `-dev` dependency),
  leaving a stale CMake cache that pinned the install path. Fix: `flutter clean`,
  then rebuild. **Never reach for `sudo`** — it only entrenches the bad cache.
- **CMake "required packages were not found"** names a **pkg-config module** (e.g.
  `libsecret-1>=0.18.4`). On Debian/Ubuntu the satisfying `.pc` file ships in the
  matching **`-dev`** package: `sudo apt install <name>-dev` (here `libsecret-1-dev`).
- **A run dies on a missing `lib*.so`** →
  `sudo apt install apt-file && sudo apt-file update && apt-file search libNAME.so`
  tells you which package provides it.
- **GL context / "Failed to create platform view rendering surface" or an OpenGL
  frame-size timeout (Linux)** → remove any forced `GDK_SCALE` / `GDK_BACKEND`
  variables; the client runs on native Wayland (see the Linux section above).
- **Planetarium blank on Linux, Flutter UI fine** → read **stderr** (the
  terminal, or the journal) for the `planetarium_overlay:` lines described in
  the Linux section.
- **Planetarium shows a blank/black sky** → on Linux, first follow the stderr
  check in the Linux section above (renderer fallback vs WebGL2). Otherwise the
  platform webview lacks WebGL2 (old WebKitGTK, or missing WebView2 runtime on
  Windows). Stars + atmosphere
  drawing = the webview path is healthy.
