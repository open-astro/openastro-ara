# Deploying OpenAstro Ara

This guide covers running `OpenAstroAra.Server` on a Raspberry Pi. Reference platform is **Raspberry Pi 4 (4 GB+) or Pi 5** on **64-bit Debian Trixie** or newer. Other ARM64 SBCs (Orange Pi 5, Rock Pi, etc.) running Trixie arm64 work best-effort. Bookworm is not supported: its glibc (2.36) is too old for the bundled astrometry libraries, so the package refuses to install there (`libc6 (>= 2.38)`) rather than installing and failing at boot.

The Flutter client (`OpenAstroAra.Client`) runs on macOS, iOS, Android, Windows, and Linux desktops. Each release has a ready-made package for the daemon on apt ([RELEASES.md](RELEASES.md#the-package-and-the-apt-repository)). For Linux and Windows the app is ready-made too ([INSTALL_APP.md](INSTALL_APP.md)). For the others, build it yourself from the same release ([RUNNING.md](RUNNING.md)). The app warns when their versions differ.

---

## Quick start

Each Ara release has a ready-made server package for the rig's computer, on the
[OpenAstro apt repository](https://apt.openastro.net). It is free for everyone.
**The first release is a beta**, and it is only in the beta area. Do step 1, then add that area
(see [Betas](#betas)), then go on with step 2. There is no stable release yet.

```bash
# 1. On the rig: add the OpenAstro apt repository, once. Skip this if you already
#    installed AlpacaBridge from it.
sudo apt install curl gpg
curl -fsSL https://apt.openastro.net/repo/openastro-archive-keyring.gpg \
    | sudo gpg --dearmor -o /usr/share/keyrings/openastro-archive-keyring.gpg
echo "deb [arch=arm64 signed-by=/usr/share/keyrings/openastro-archive-keyring.gpg] https://apt.openastro.net trixie main" \
    | sudo tee /etc/apt/sources.list.d/openastro.list
#    To try betas too, see "Betas" below.

# 2. Install Ara Server (apt brings what it needs, such as libcfitsio10; the plate
#    solver is inside)
sudo apt update
sudo apt install openastroara-server

# 3. Star database for the plate solver: download it from the app, not the shell.
#    The setup wizard's review screen works out each camera's field of view and
#    downloads the right ASTAP database after Save; Settings → Sky data lists them
#    all as packages: W08 (0.5 MB, fields wider than 20°), G05 (105 MB, 6–20°),
#    D05 (109 MB, 1–6°, most refractors), D50 (0.95 GB, 0.5–1°) and D80 (1.3 GB,
#    narrower than 0.5°); the one the profile's optics call for is marked
#    Recommended, and several can coexist for several rigs. They install under
#    /var/lib/astap (the profile's index path,
#    Settings → Plate solving), one subdirectory per package, and the daemon passes
#    the right one to astap_cli with -d/-D per solve. The download needs the Pi
#    online once and ~1.7 GB free on the root volume; the daemon refuses it with a
#    clear message otherwise.
#    A database you placed in /var/lib/astap by hand (any earlier install) keeps
#    working and takes precedence over a package copy of the same database.

# 4. The systemd unit auto-starts on first install
sudo systemctl status openastroara-server

# 5. Verify the daemon is responding
curl http://$(hostname -s).local:5555/healthz   # expect "ok"
```

That's it. The Flutter client auto-discovers the daemon via mDNS (`_openastroara._tcp.local`) on the same LAN.

The package recommends the sibling packages the full experience expects — the AlpacaBridge
equipment hub and the guider daemon. They are in the same apt repository, so apt installs them
too. Pass `--no-install-recommends` for a daemon-only install.

### Betas

A beta is only in the beta area of the apt repository. Add that area in its own file, then go on
with step 2 of the Quick start:

```bash
printf '%s\n' 'Types: deb' 'URIs: https://apt.openastro.net' 'Suites: trixie' \
    'Components: beta' 'Architectures: arm64' \
    'Signed-By: /usr/share/keyrings/openastro-archive-keyring.gpg' \
    | sudo tee /etc/apt/sources.list.d/alpacabridge-beta.sources
```

Leave `openastro.list` at `trixie main`. AlpacaBridge writes the same file when you set **Update
channel** to **Beta** in its Software Update card, so you can use the card instead. The beta area also
brings betas of AlpacaBridge: `sudo apt upgrade` installs them, and so does step 2 when AlpacaBridge
is not on the rig yet. For the stable one, install AlpacaBridge before you add the beta area.

To go back, choose **Stable** in the card, or delete the file and run `sudo apt update`. apt then keeps
the beta you have until a newer stable version is out.

### Build the package yourself

Build on the Pi itself, or in an arm64 Debian trixie machine or container
([RUNNING.md](RUNNING.md) lists the .NET SDK and tools).

```bash
# Get the source with its submodules: clone it, or unpack a release's
# openastro-ara-<version>-source.tar.gz after checking its .sha256. For a release,
# add `--branch v<version>` to the clone. Do not use GitHub's "Source code" links:
# they leave out the submodules.
git clone --recurse-submodules https://github.com/open-astro/openastro-ara.git
cd openastro-ara

# Build the daemon, its astrometry natives and the ASTAP solver, then the .deb
# (`sudo apt install build-essential fpc` first; see "Manual install" below for details).
dotnet publish OpenAstroAra.Server -c Release -r linux-arm64 --self-contained -p:PublishAot=false -o ./publish/arm64
scripts/build-astrometry-natives.sh ./publish/arm64
scripts/build-astap-cli.sh ./publish/arm64
packaging/build-deb.sh ./publish/arm64 "$(python3 scripts/version.py --deb)" ./dist
sudo apt install ./dist/openastroara-server_*_arm64.deb
```

Then go on with step 3 of the Quick start.

---

## What gets installed

| Path | Purpose | Owner |
|---|---|---|
| `/opt/openastroara/` | Self-contained .NET runtime + `OpenAstroAra.Server` binary + the `liberfa.so` / `libsupernovas.so` astrometry natives + the bundled multi-core `astap_cli` plate solver | `openastroara:openastroara` |
| `/dev/shm/openastroara/PlateSolver/` | The frame handed to the solver, one per solve (RAM; falls back to the service's local app-data folder when `/dev/shm` is unavailable) | `openastroara:openastroara` |
| `/var/lib/astap/` | ASTAP star databases, one subdirectory per Data Manager package (`astap-d80/`, …; step 3 above). The solver binary itself ships in `/opt/openastroara` | `openastroara:openastroara` |
| `/etc/openastroara/server.env` | Environment overrides (`OPENASTROARA_PORT`, `OPENASTROARA_PUSHED_UPDATE`; see `server.env.example` next to it) | `root:openastroara`, 640 |
| `/var/lib/openastroara/` | Profile + SQLite catalog (`profile.json`, `openastroara.db`), and this box's own id (`server.uuid`, see [Copying a rig](#copying-a-rig)) | `openastroara:openastroara` |
| `/var/log/openastroara/` | Rotated log files (Serilog file sink) | `openastroara:openastroara` |
| `/media/openastroara/` | Captures save path (mount your USB SSD here — see below). Not created by the package: the storage step makes it, and the daemon starts fine without it | `openastroara:openastroara` |
| `/etc/systemd/system/openastroara-server.service` | systemd unit | root |

The daemon runs as the dedicated `openastroara` system user; it never runs as root.

The first lines of the log say `Astrometry natives loaded (ERFA + SuperNOVAS)`. A
`Astrometry natives incomplete` warning there means the package is broken (or a manual
install skipped `scripts/build-astrometry-natives.sh`): slews still work, but altitude,
sun and moon conditions, the meridian-flip projection and polar-align solving fail until
the two `.so` files are next to the binary.

---

## Storage setup (required)

The captures volume must be **ext4** + writable by the `openastroara` user. The daemon refuses to start if the configured save path isn't ext4 per §28.9.

```bash
# 1. Identify the drive
lsblk

# 2. Reformat as ext4 if needed (DESTRUCTIVE; uses the entire device)
sudo mkfs.ext4 /dev/sda1

# 3. Get the UUID
sudo blkid /dev/sda1

# 4. Add to /etc/fstab — replace <uuid> with the value from blkid
echo "UUID=<uuid>  /media/openastroara  ext4  defaults,data=ordered,noatime,errors=remount-ro  0  2" | sudo tee -a /etc/fstab

# 5. Mount
sudo mkdir -p /media/openastroara
sudo mount /media/openastroara
sudo chown -R openastroara:openastroara /media/openastroara
```

The `errors=remount-ro` flag means a corrupted filesystem will remount read-only mid-session rather than allowing further damage. The daemon detects this and emits `storage.error` to the client.

A USB SSD is **strongly recommended** over USB stick — flash sticks don't sustain the §28.7 atomic-write durability budget on multi-hour sessions. Quality SSDs (Samsung T7, SanDisk Extreme, etc.) keep fsync latency well under the §28.7 ≤ 200 ms ceiling.

---

## UPS recommendation (advisory)

A USB-attached UPS keeps the Pi alive long enough on power loss to finish the in-flight FITS atomic-write, checkpoint the SQLite WAL, pause the sequence, and park the mount per §35's safety policy. ARA works fine without one — this is a "for night-long unattended runs, strongly consider" recommendation, not a requirement.

Recommended UPS HATs:
- **Geekworm X728** — clean 12V → 5V conversion, GPIO shutdown signal
- **PiJuice** — popular community choice, smaller capacity
- Generic 12V UPS HATs from Waveshare / Aliexpress — verify community reports

---

## Logs + diagnostics

```bash
# systemd journal
journalctl -u openastroara-server -f

# Serilog file sink (rotated daily, 14-day retention)
sudo ls -la /var/log/openastroara/
sudo tail -f /var/log/openastroara/openastroara-*.log

# Health probe
curl http://localhost:5555/healthz

# Full server-state snapshot (§60.4)
curl http://localhost:5555/api/v1/server/state | jq
```

---

## Updating

The daemon does NOT auto-update. Update it with apt, over ssh or at the rig, and update the app
to the same release too ([INSTALL_APP.md](INSTALL_APP.md), or rebuild it). A new release can take a few hours to reach apt:

```bash
sudo apt update
sudo apt install openastroara-server
# systemd unit + DB schema migrations apply automatically on restart
```

Don't upgrade while a sequence is running — finish or stop the run first (the client warns via
the §34.7 imminent-restart event when a restart is pending).

**Packages sent over the network are refused.** The daemon has a route that takes a package from
another computer and installs it as root (`POST /api/v1/server/update`). Ara has no login, so
anyone on the rig's network could use it. It is therefore off, and answers 403 with the reason.
No Ara app uses it. If you have a tool of your own that does, set `OPENASTROARA_PUSHED_UPDATE=1`
in `/etc/openastroara/server.env` and run `sudo systemctl restart openastroara-server`.
Installing with `apt` or `dpkg` on the rig does not use this route and always works.

Settings persist via `profile.json` + the SQLite catalog at `/var/lib/openastroara/` — neither is touched by upgrade.

### Copying a rig

Each box has its own id in `/var/lib/openastroara/server.uuid`. It stays the same after a restart or
an update. The app knows its rig by it on an iPhone or iPad and when it searches the network; elsewhere
it goes by the hostname. The file also holds a hash of the board's serial number and a hash of
`/etc/machine-id`, so a copy is noticed:

- **You copy the card or the data folder to a second Pi**: the copy makes its own id at its first
  start. The first box keeps its id. There is no file to delete, but a copied card needs its own
  hostname (see below).
- **You move the card to a new board**: it gets a new id. If the app waits for a tap, pick the rig once.
- **A PC has no such serial number**: only `/etc/machine-id` tells two PCs apart. A copy of the data
  folder on another PC gets its own id. A copy of the whole disk does not, because it brings the same
  `/etc/machine-id`, and the app takes the two for one rig. Delete `server.uuid` on the copy and run
  `sudo systemctl restart openastroara-server`. A new system on the same PC counts as another PC.

**Give the copy its own hostname.** A copied card or disk also has the first rig's hostname, and its own
id does not make up for that. With one name for two rigs, an iPhone or iPad can list only one of them,
and on other devices the app can connect to the wrong one by itself. On the copy:

```bash
sudo hostnamectl set-hostname <new-name>
sudo reboot
```

---

## Uninstall

```bash
sudo apt remove openastroara-server         # removes binaries + unit
sudo apt purge  openastroara-server         # also removes /etc/openastroara/

# /var/lib/openastroara/ + /media/openastroara/ are NOT touched by purge —
# delete manually if you want to nuke captures + settings:
sudo rm -rf /var/lib/openastroara
# /media/openastroara is your captures drive; don't delete unless you mean it
```

---

## Manual install (no .deb)

If you're building from source or testing a development branch:

```bash
# 1. Run the per-Pi setup
sudo useradd -r -s /usr/sbin/nologin openastroara
sudo mkdir -p /opt/openastroara /etc/openastroara /var/lib/openastroara /var/log/openastroara
sudo chown -R openastroara:openastroara /opt/openastroara /var/lib/openastroara /var/log/openastroara
sudo chown root:openastroara /etc/openastroara
sudo chmod 750 /etc/openastroara

# 2. Install the runtime dependencies (libfontconfig1 is for the image previews)
sudo apt install libcfitsio10 libfontconfig1

# 3. Copy your linux-arm64 publish output into /opt/openastroara/
# (built via `dotnet publish OpenAstroAra.Server -c Release -r linux-arm64 --self-contained -p:PublishAot=false -o ./publish/arm64`)
# The ERFA/SuperNOVAS astrometry natives are NOT produced by `dotnet publish`; build them into the
# same directory first (on the Pi itself: `sudo apt install build-essential`; cross-compiling
# from x86-64: `sudo apt install gcc-aarch64-linux-gnu` and prefix with `CC=aarch64-linux-gnu-gcc`).
scripts/build-astrometry-natives.sh ./publish/arm64
ls publish/arm64/liberfa.so publish/arm64/libsupernovas.so   # both must exist
# The bundled ASTAP solver is not produced by `dotnet publish` either: the profile's default solver
# path is /opt/openastroara/astap_cli, so build it into the same directory (`sudo apt install fpc`;
# the submodule needs `git submodule update --init third_party/astap`; fpc has no cross units, so run
# this on the Pi or in an arm64 container).
scripts/build-astap-cli.sh ./publish/arm64
ls publish/arm64/astap_cli   # must exist
sudo cp -r publish/arm64/* /opt/openastroara/
sudo chown -R openastroara:openastroara /opt/openastroara

# 4. Drop the systemd unit (see playbook §13.3 for the full file)
sudo systemctl daemon-reload
sudo systemctl enable --now openastroara-server
```

---

## Troubleshooting

**Daemon won't start, `journalctl` shows "Storage drive is formatted as ..."**
The captures volume isn't ext4. See [Storage setup](#storage-setup-required).

**journalctl shows "Cannot load libcfitsio" at boot, or captures fail with `DllNotFoundException: 'cfitsio'`**
`sudo apt install libcfitsio10` — the .deb dependency should pull this in automatically, but if you're on a sparse distro you may need it explicitly. The daemon keeps running without it, but every capture fails at the FITS write. The boot line lists every candidate it tried; a library outside the loader path can be named with `OPENASTROARA_CFITSIO_PATH=/full/path/to/libcfitsio.so.10`. It loads a native library into the daemon, so set it only in the root-owned unit (`Environment=` in a `systemctl edit` drop-in), never in a shell profile.

**journalctl shows "DUT1 requested ... past the bundled IERS table"**
The daemon computes sidereal time with a bundled snapshot of the IERS UT1-UTC series (about a year of predictions past the release date). Past its end it extends the series with the IERS long-term formula, which stays within a few hundredths of a second for many months, so pointing is not affected in practice; a newer release carries a fresh table. To refresh in place, download <https://datacenter.iers.org/data/9/finals2000A.all> onto the Pi and name it with `OPENASTROARA_DUT1_TABLE=/full/path/finals2000A.all` in the root-owned unit (`Environment=` in a `systemctl edit` drop-in). The boot log line `IERS DUT1 table (...)` shows the span in use.

**Client can't discover the daemon**
- mDNS announces require LAN multicast — verify the Pi's network supports it (most home networks do; some enterprise networks block multicast)
- Check the firewall: `sudo ufw status` — port 5555/tcp must be open
- Direct connection: enter the Pi's IP + port in the Flutter client's manual-connect dialog

**Devices on the Pi's own AlpacaBridge time out after moving the Pi to another network**
Ara dials the bridge on the same box as `localhost` (`127.0.0.1:6800`), so it keeps working whichever network, NIC or router the Pi is on, and a device saved under an address the Pi no longer has is found again on its own bridge at the next boot. That needs AlpacaBridge listening on loopback: its default (`*:6800`) does; `ss -ltn | grep 6800` should show `*:6800` or `0.0.0.0:6800`, not only a LAN address. A device the bridge has since given a new UniqueID (the ZWO dew heater under AlpacaBridge 5) is picked once more in the client.

**Captures refused: "the store drive is ejected/unmounted"**
The journal's §29 pre-capture line means nothing is mounted at `/media/openastroara`; `mount | grep /media/openastroara` to verify, then reconnect the drive or choose a store. A drive that is mounted but read-only passes that check and the frame write fails instead: if `errors=remount-ro` triggered, run `sudo fsck -y /dev/sdaN` and `sudo mount -o remount,rw /media/openastroara`.

See [`design/PORT_PLAYBOOK.md`](../design/PORT_PLAYBOOK.md) §13 + §29 for deeper detail.
