# Install the app

This page is for people who want to use Ara and not build it. You need two parts of the
**same version**:

- **Ara Server** on the computer at the telescope: see [DEPLOY.md](DEPLOY.md#quick-start).
- **The app** on the computer that you sit at: this page.

**There is no release yet.** From the first one on, the app is on the
[releases page](https://github.com/open-astro/openastro-ara/releases), under the notes of its
version. It is free for everyone.

A ready-made app exists for Windows and Linux. For macOS, Android and iOS you still build it
yourself ([RUNNING.md](RUNNING.md)).

A version with `beta` in its name is a test version. Use it only on a rig where a problem
tonight is acceptable, and stay near the mount.

## Windows

You need Windows 10 or 11, 64-bit. You need no administrator rights.

1. Download the installer for your computer. **Settings, System, About** shows the kind of
   processor beside "System type":
   - `openastroara-client-<version>-windows-x64-setup.exe` for an "x64-based processor". This is
     the right one for most computers.
   - `openastroara-client-<version>-windows-arm64-setup.exe` for an "ARM-based processor".
2. Check the file. Download the file with the same name and `.sha256` at the end too, open
   PowerShell in the folder of the download, and run this. It must say `True`:

   ```powershell
   $f = (Get-Item openastroara-client-*-setup.exe)
   (Get-FileHash $f).Hash -eq (Get-Content "$f.sha256").Split(' ')[0]
   ```

3. Start the installer. It is not signed yet, so Windows can say "Windows protected your PC".
   Go on only if the check said `True`: choose **More info**, then **Run anyway**.
4. Start **OpenAstro Ara** from the Start menu.

The sky map needs Microsoft Edge WebView2. Windows 11 has it. If your computer has none, the
installer gets it from Microsoft, so stay connected to the internet for the installation.

To update, close Ara and start the installer of the new version. Your settings stay. To remove
Ara, open **Settings, Apps** in Windows and uninstall OpenAstro Ara. The settings stay there too.

## Linux

You need a 64-bit Intel or AMD computer and a Wayland desktop. Ara is tried on Ubuntu 24.04,
Fedora and Arch. An older system than Ubuntu 24.04 can be too old to start the app.

1. Download the file `openastroara-client-<version>-linux-x86_64.tar.gz` and the file with the
   same name and `.sha256` at the end. Do not use "Source code": that is not the app.
2. Open a terminal in the folder of the download and check the file. It must say `OK`:

   ```bash
   sha256sum -c openastroara-client-*-linux-x86_64.tar.gz.sha256
   ```

3. Install what the app needs from your system. Without the GStreamer packages the safety
   alarm makes no sound.

   ```bash
   # Ubuntu, Kubuntu
   sudo apt install libwebkit2gtk-4.1-0 libgtk-3-0t64 gstreamer1.0-plugins-base gstreamer1.0-plugins-good gstreamer1.0-pipewire libsecret-1-0
   # Fedora
   sudo dnf install webkit2gtk4.1 gtk3 gstreamer1-plugins-base gstreamer1-plugins-good pipewire-gstreamer libsecret
   # Arch
   sudo pacman -S --needed webkit2gtk-4.1 gtk3 gst-plugins-base gst-plugins-good gst-plugin-pipewire libsecret
   ```

4. Unpack it where you want to keep it, and start it:

   ```bash
   tar xzf openastroara-client-*-linux-x86_64.tar.gz
   ./openastroara-client-*-linux-x86_64/openastroara
   ```

To update, unpack the new version next to the old one and start that. Your settings stay. Then
delete the old folder. To remove Ara, delete the folder.

If the app says that it needs a Wayland session, log out, choose Wayland at the login screen
and log in again. For a sky that stays black or an alarm without sound, see
[RUNNING.md](RUNNING.md#linux).
