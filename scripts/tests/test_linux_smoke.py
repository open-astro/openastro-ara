"""The Linux smoke (#1202, #1203): what counts as an app that works, which packages
it gets, and what the two shell scripts do with their container.

The app itself runs in CI only. These hold the judge to account: it must turn
down a blank picture, a missing library and a logged fault, or the green check
says nothing.
"""

import importlib.util
import os
import random
import socket
import struct
import subprocess
import sys
import tempfile
import textwrap
import unittest
import zlib
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPTS = REPO_ROOT / "scripts"


def load(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), SCRIPTS / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


check = load("check-linux-smoke")
runtime = load("linux-runtime-packages")
close = load("linux-smoke-close")

WIDTH, HEIGHT = 480, 360
SKY = (30, 40, 450, 300)
LOG = """\
** Message: 03:21:34.399: planetarium_overlay: no DRM render node is present, setting WEBKIT_DISABLE_DMABUF_RENDERER=1
(org.openastro.openastroara:12): Gdk-CRITICAL **: 03:21:34.420: gdk_seat_get_keyboard: assertion 'GDK_IS_SEAT (seat)' failed
[ 234635.393]  -> xdg_toplevel@31.set_app_id("org.openastro.openastroara")
** Message: 03:21:34.846: planetarium_overlay: Wayland display, using a subsurface
** Message: 03:21:36.189: planetarium_overlay: setBounds 30,40 200x200 (visible 0)
** Message: 03:21:36.189: planetarium_overlay: setBounds 30,40 874x532 (visible 1)
** Message: 03:21:36.189: planetarium_overlay: setBounds 30,40 450x300 (visible 1)
"""


def png(rows, filters=(0,)):
    """An RGB PNG of [rows] (bytes each), its rows packed with [filters] in turn."""
    stride, packed, above = len(rows[0]), b"", bytes(len(rows[0]))
    for y, row in enumerate(rows):
        how, line = filters[y % len(filters)], bytearray()
        for i in range(stride):
            left, corner = (row[i - 3], above[i - 3]) if i >= 3 else (0, 0)
            up = above[i]
            guess = left + up - corner
            nearest = min((left, up, corner), key=lambda v: abs(guess - v))
            line.append((row[i] - (0, left, up, (left + up) // 2, nearest)[how]) & 255)
        packed += bytes([how]) + line
        above = row

    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))

    head = struct.pack(">IIBBBBB", stride // 3, len(rows), 8, 2, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", head) + chunk(b"IDAT", zlib.compress(packed)) + chunk(b"IEND", b"")


def screen(bars=True, sky=True, page_bar=True):
    """The app's window: its [bars] around the sky page, that page's own row of
    buttons ([page_bar]) and the [sky] itself. What is off is one flat colour."""
    dice = random.Random(1)
    x, y, w, h = SKY
    rows = []
    for at in range(HEIGHT):
        row = bytearray(b"\x10\x10\x10" * WIDTH)
        if bars and at < y:
            row[:] = dice.randbytes(WIDTH * 3)
        if (sky and at >= y + h * 0.15) or (page_bar and y <= at < y + h * 0.1):
            row[x * 3 : (x + w) * 3] = dice.randbytes(w * 3)
        rows.append(bytes(row))
    return png(rows)


class PictureTest(unittest.TestCase):
    def test_a_window_with_its_bars_and_a_sky_passes(self):
        self.assertEqual(check.picture_faults(LOG, screen()), [])

    def test_a_blank_picture_fails(self):
        faults = check.picture_faults(LOG, screen(bars=False, sky=False, page_bar=False))
        self.assertEqual(len(faults), 2, faults)

    def test_a_page_with_its_buttons_and_no_sky_under_them_fails(self):
        faults = check.picture_faults(LOG, screen(sky=False))
        self.assertEqual(len(faults), 1, faults)
        self.assertIn("the sky is blank", faults[0])

    def test_a_sky_in_an_app_that_drew_nothing_itself_fails(self):
        faults = check.picture_faults(LOG, screen(bars=False))
        self.assertEqual(len(faults), 1, faults)
        self.assertIn("top bar is blank", faults[0])

    def test_an_app_that_never_showed_the_sky_fails(self):
        log = LOG.replace("(visible 1)", "(visible 0)")
        self.assertIn("did not open Planning", check.picture_faults(log, screen())[0])

    def test_a_picture_that_is_cut_short_or_none_fails(self):
        self.assertIn("can't be read", check.picture_faults(LOG, b"")[0])
        self.assertIn("can't be read", check.picture_faults(LOG, screen()[:-5000])[0])

    def test_every_png_filter_is_read_back(self):
        dice = random.Random(2)
        rows = [dice.randbytes(30) for _ in range(10)]
        for filters in ((0,), (1,), (2,), (3,), (4,), (4, 3, 2, 1, 0)):
            with self.subTest(filters=filters):
                self.assertEqual(check.read_png(png(rows, filters)), (10, 10, 3, b"".join(rows)))


class LogTest(unittest.TestCase):
    def test_a_clean_log_passes_with_the_complaint_about_no_keyboard(self):
        self.assertEqual(check.log_faults(LOG), [])

    def test_each_line_the_app_must_log_is_missed(self):
        for line in LOG.splitlines()[0], LOG.splitlines()[2], LOG.splitlines()[3]:
            with self.subTest(line=line):
                self.assertEqual(len(check.log_faults(LOG.replace(line, ""))), 1)

    def test_a_logged_overlay_or_gdk_fault_fails(self):
        for line in (
            "** (org.openastro.openastroara:12): WARNING **: 03:21:35.1: planetarium_overlay: WebKit web process crashed; reloading",
            "(org.openastro.openastroara:12): Gdk-CRITICAL **: 03:21:35.1: gdk_window_show: assertion 'GDK_IS_WINDOW (window)' failed",
        ):
            with self.subTest(line=line):
                self.assertEqual(check.log_faults(f"{LOG}{line}\n"), [f"the app logged a fault: {line}"])

    def test_the_lines_looked_for_are_the_ones_the_runner_writes(self):
        overlay = (REPO_ROOT / "client/openastroara_client/linux/runner/planetarium_overlay.cc").read_text()
        self.assertIn(f'g_message("{check.SAID[0]}")', overlay)
        reason, _, rest = check.SAID[1].removeprefix("planetarium_overlay: ").partition(", ")
        self.assertIn(f'reason = "{reason}";', overlay)
        self.assertIn(f'g_message("planetarium_overlay: %s, {rest}"', overlay)
        self.assertIn(f'reason = "{check.PROBES["refused"][0].removeprefix("planetarium_overlay: ").partition(", ")[0]}";', overlay)


class InstalledTest(unittest.TestCase):
    """The part of linux-smoke-container.sh that starts the app from the package,
    with an app of its own and no wait."""

    def start(self, app):
        script = (SCRIPTS / "linux-smoke-container.sh").read_text()
        function = script[script.index("installed() {") : script.index("# A step of the session")]
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "openastroara").write_text(f"#!/bin/sh\n{app}\n")
            (Path(tmp) / "openastroara").chmod(0o755)
            (Path(tmp) / "log").write_text(LOG)
            return subprocess.run(
                ["bash", "-c", f"set -euo pipefail\nsleep() {{ command sleep 0.2; }}\n{function}\ninstalled"],
                env={**os.environ, "PATH": f"{tmp}:{os.environ['PATH']}", "seen": tmp, "here": str(SCRIPTS)},
                capture_output=True,
                text=True,
            )

    def test_an_app_that_stays_up_with_a_clean_log_passes(self):
        run = self.start('cat "$seen/log"; exec sleep 60')
        self.assertEqual((run.returncode, run.stdout), (0, "The installed app is up.\n"))

    def test_an_app_that_ends_or_logs_a_fault_or_nothing_fails(self):
        for app, why in (
            ('cat "$seen/log"', "the installed app ended by itself"),
            ('cat "$seen/log"; echo "Gdk-CRITICAL **: bad"; exec sleep 60', "the app logged a fault: Gdk-CRITICAL **: bad"),
            ("exec sleep 60", "the app did not log"),
        ):
            with self.subTest(app=app):
                run = self.start(app)
                self.assertNotEqual(run.returncode, 0)
                self.assertIn(why, run.stdout)


class ProbesTest(unittest.TestCase):
    """What the app logs on its choice of how WebKit draws, with no screen to open."""

    END = "\n(org.openastro.openastroara:12): Gtk-WARNING **: 08:40:31.6: cannot open display: \n"
    EMPTY = f"** Message: 08:40:31.6: {check.SAID[1]}\n{END}"
    REFUSED = f"smoke: gbm_bo_create refused\n** Message: 08:40:31.6: {check.PROBES['refused'][0]}\n{END}"

    def test_the_expected_reason_in_each_case_passes(self):
        for name, said in ("empty", self.EMPTY), ("refused", self.REFUSED), ("preset", self.END):
            with self.subTest(name=name):
                self.assertEqual(check.probe_faults(name, said), [])

    def test_another_reason_or_none_fails(self):
        slow = self.REFUSED.replace("no DRM render node can back a GBM buffer", "the GBM probe did not complete after 2001 ms")
        for name, said in (("empty", self.REFUSED), ("empty", self.END), ("refused", slow), ("preset", self.EMPTY), ("preset", slow)):
            with self.subTest(name=name, said=said):
                faults = check.probe_faults(name, said)
                self.assertEqual(len(faults), 1)
                self.assertIn("the app logged", faults[0])

    def test_a_probe_that_showed_nothing_fails(self):
        for name, said in (("preset", ""), ("empty", check.SAID[1]), ("refused", self.EMPTY)):
            with self.subTest(name=name, said=said):
                self.assertIn("nothing was checked", check.probe_faults(name, said)[0])

    def test_the_check_of_the_probes_reads_all_three(self):
        with tempfile.TemporaryDirectory() as tmp:
            for name in ("empty", "refused", "preset"):
                (Path(tmp) / f"probe-{name}.txt").write_text("")
            self.assertEqual(len(check.faults_of("probes", Path(tmp))), 3)

    def test_the_card_that_refuses_says_the_line_looked_for(self):
        self.assertIn(f'"{check.REFUSED}\\n"', (SCRIPTS / "linux-smoke-gbm.c").read_text())


class LibrariesTest(unittest.TestCase):
    LDD = "/bundle/openastroara:\n\tlibflutter_linux_gtk.so => /bundle/lib/libflutter_linux_gtk.so (0x1)\n"

    def test_a_missing_library_or_symbol_version_fails(self):
        self.assertEqual(check.missing_libraries(self.LDD), [])
        lost = check.missing_libraries(self.LDD + "\tlibwebkit2gtk-4.1.so.0 => not found\n" * 2)
        self.assertEqual(len(lost), 1, lost)
        self.assertIn("libwebkit2gtk-4.1.so.0", lost[0])
        old = "/bundle/openastroara: /lib/libc.so.6: version `GLIBC_2.41' not found (required by /bundle/openastroara)\n"
        self.assertIn("GLIBC_2.41", check.missing_libraries(self.LDD + old)[0])

    def test_an_ldd_that_saw_no_bundle_fails(self):
        self.assertEqual(len(check.missing_libraries("")), 1)


class UnwindTest(unittest.TestCase):
    """Where C++ gets the functions that carry a thrown error to its catch."""

    def lines(self, *sources):
        said = "        12:\tbinding file /lib/libstdc++.so.6 [0] to {} [0]: normal symbol `{}' [GCC_3.0]\n"
        return "".join(said.format(source, name) for source, name in sources)

    def test_libgcc_for_every_function_passes(self):
        gcc = "/lib/libgcc_s.so.1"
        self.assertEqual(check.unwind_faults(self.lines((gcc, "_Unwind_RaiseException"), (gcc, "_Unwind_GetIPInfo"))), [])

    def test_a_function_from_flutters_library_fails(self):
        gcc, flutter = "/lib/libgcc_s.so.1", "/bundle/lib/libflutter_linux_gtk.so"
        faults = check.unwind_faults(self.lines((flutter, "_Unwind_RaiseException"), (gcc, "_Unwind_GetIPInfo")))
        self.assertEqual(len(faults), 1)
        self.assertIn("_Unwind_RaiseException comes from libflutter_linux_gtk.so", faults[0])

    def test_a_loader_that_said_nothing_fails(self):
        self.assertEqual(len(check.unwind_faults("")), 1)

    def test_the_check_of_the_libraries_reads_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            (Path(tmp) / "ldd.txt").write_text("/bundle/lib/libflutter_linux_gtk.so:\n")
            (Path(tmp) / "unwind.txt").write_text(self.lines(("/bundle/lib/libflutter_linux_gtk.so", "_Unwind_RaiseException")))
            self.assertEqual(len(check.faults_of("libraries", Path(tmp))), 1)


class StartTest(unittest.TestCase):
    def bundle(self, app):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        (root / "lib").mkdir()
        if app is not None:
            (root / "lib" / "libapp.so").write_bytes(app)
        return str(root)

    def run_check(self, what, folder):
        return subprocess.run(
            ["python3", str(SCRIPTS / "check-linux-smoke.py"), what, folder], capture_output=True, text=True
        ).returncode

    def test_a_release_bundle_with_the_smoke_start_in_it_fails(self):
        with_it, without = self.bundle(b"\0--smoke-planning\0"), self.bundle(b"\0other\0")
        self.assertEqual((self.run_check("no-start", with_it), self.run_check("no-start", without)), (1, 0))
        self.assertEqual((self.run_check("has-start", with_it), self.run_check("has-start", without)), (0, 1))

    def test_a_folder_that_is_no_bundle_passes_neither_way(self):
        empty = self.bundle(None)
        self.assertEqual((self.run_check("no-start", empty), self.run_check("has-start", empty)), (1, 1))

    def test_the_start_looked_for_is_the_one_the_app_reads(self):
        main = (REPO_ROOT / "client/openastroara_client/lib/main.dart").read_text()
        self.assertIn(f"kSmokeBuild && args.contains('--{check.START.decode()}')", main)


class RuntimePackagesTest(unittest.TestCase):
    TABLE = """
  | Need | Debian/Ubuntu | Fedora | Arch |
  |---|---|---|---|
  | Sound | `snd-{base,good}`, `snd-pw` | `sound` | `sound` |
  | Files | `portal` + `-gnome`/`-kde` | same | same |
  | GPS (optional) | `gps` | `gps` | `gps` |

  | Need | `not-this-table` | x | y |
"""

    def test_a_cell_is_read_as_its_package_names(self):
        self.assertEqual(runtime.packages(self.TABLE, "debian"), ["snd-base", "snd-good", "snd-pw", "portal"])
        self.assertEqual(runtime.packages(self.TABLE, "arch"), ["sound", "portal"])

    def test_the_optional_rows_are_asked_for_on_their_own(self):
        self.assertEqual(runtime.packages(self.TABLE, "arch", optional=True), ["gps"])
        said = subprocess.run(
            ["python3", str(SCRIPTS / "linux-runtime-packages.py"), "debian", "optional"], capture_output=True, text=True
        )
        self.assertEqual(said.stdout.split(), runtime.packages(runtime.RUNNING.read_text(), "debian", optional=True))
        self.assertIn("xdg-desktop-portal", said.stdout.split())

    def test_a_table_it_cannot_read_is_an_error_and_not_fewer_packages(self):
        for old, new in (("`sound` | `sound`", "`sound` | sound"), ("| Need | Debian/Ubuntu", "| Needs | Debian"), ("`snd-pw`", "`snd pw`")):
            with self.subTest(new=new), self.assertRaises(ValueError):
                text = self.TABLE.replace(old, new)
                runtime.packages(text, "arch" if "sound" in new else "debian")

    def test_running_md_names_the_web_engine_for_every_family(self):
        text = runtime.RUNNING.read_text()
        for family in runtime.FAMILIES:
            with self.subTest(family=family):
                self.assertTrue(any("webkit2gtk" in p for p in runtime.packages(text, family)))


class InstallTest(unittest.TestCase):
    """The part of linux-smoke-container.sh that knows the families, with package
    commands that write down what they are told."""

    def packages(self, family, image="x:1", fails=0, add="one two"):
        """Run refresh() and add() as install() does; the first [fails] commands fail."""
        script = (SCRIPTS / "linux-smoke-container.sh").read_text()
        functions = script[script.index("# A download can fail") : script.index("# What the family's own tools say")]
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for command in ("apt-get", "dnf", "pacman"):
                (root / command).write_text(
                    '#!/bin/sh\necho "${0##*/} $@" >>"$TOLD"\n[ "$(wc -l <"$TOLD")" -gt "$FAILS" ] || { echo "no answer"; exit 1; }\n'
                )
                (root / command).chmod(0o755)
            functions = functions.replace("/etc/pacman.d/mirrorlist", str(root / "mirrorlist"))
            run = subprocess.run(
                ["bash", "-c", f'set -euo pipefail\nsleep() {{ :; }}\n{functions}\npackages refresh\npackages add {add}\necho "$(tools)"'],
                env={"PATH": f"{root}:/usr/bin:/bin", "TOLD": str(root / "told"), "FAILS": str(fails)}
                | {"family": family, "image": image, "seen": tmp},
                capture_output=True,
                text=True,
            )
            read = lambda name: (root / name).read_text() if (root / name).exists() else ""
            return run, read("told").splitlines(), read("mirrorlist")

    def test_each_family_installs_with_its_own_command_and_nothing_extra(self):
        for family, image, last in (
            ("debian", "ubuntu:24.04", "apt-get install -y -q --no-install-recommends one two"),
            ("fedora", "fedora:45", "dnf install -y --setopt=install_weak_deps=False one two"),
            ("arch", "archlinux:base-20261220.0.641360", "pacman -S --noconfirm --needed one two"),
        ):
            with self.subTest(family=family):
                run, told, _ = self.packages(family, image)
                self.assertEqual((run.returncode, told[-1]), (0, last), run.stdout)
                self.assertIn("weston", run.stdout)

    def test_the_apps_package_is_installed_from_its_file_with_what_it_depends_on(self):
        for family, image, command in (
            ("debian", "ubuntu:24.04", "apt-get install -y -q --no-install-recommends"),
            ("fedora", "fedora:45", "dnf install -y --setopt=install_weak_deps=False"),
            ("arch", "archlinux:base-20261220.0.641360", "pacman -U --noconfirm --needed"),
        ):
            with self.subTest(family=family):
                file = str(SCRIPTS / "linux-smoke.sh")  # any file
                run, told, _ = self.packages(family, image, add=file)
                self.assertEqual((run.returncode, told[-1]), (0, f"{command} {file}"), run.stdout)

    def test_arch_takes_the_packages_of_the_day_of_its_image(self):
        _, told, mirrors = self.packages("arch", "archlinux:base-20261220.0.641360")
        self.assertEqual(mirrors, "Server = https://archive.archlinux.org/repos/2026/12/20/$repo/os/$arch\n")
        self.assertEqual(told[0], "pacman -Syu --noconfirm")
        for image in ("archlinux:latest", "archlinux:base"):
            with self.subTest(image=image):
                run, told, _ = self.packages("arch", image)
                self.assertNotEqual(run.returncode, 0)
                self.assertEqual(told, [])
                self.assertIn("no date in the image's name", run.stdout)

    def test_an_optional_package_that_does_not_exist_fails(self):
        for family, image, fails, told in (
            ("debian", "x:1", 0, "apt-get install --simulate --no-install-recommends one two"),
            ("arch", "archlinux:base-20261220.0.1", 0, "pacman -Si one two"),
            # dnf says nothing and ends well when it finds none, as the one here does.
            ("fedora", "x:1", 1, "dnf repoquery --quiet one"),
        ):
            with self.subTest(family=family):
                run, last, _ = self.packages(family, image, add="one two\npackages known one two")
                self.assertEqual((run.returncode, last[-1]), (fails, told), run.stdout)
        self.assertIn("no package one", run.stdout)

    def test_a_download_is_tried_three_times(self):
        self.assertEqual(self.packages("fedora", fails=2)[0].returncode, 0)
        run, told, _ = self.packages("fedora", fails=3)
        self.assertNotEqual(run.returncode, 0)
        self.assertEqual(len(told), 3)
        self.assertIn("no answer", run.stdout)
        self.assertIn("::error::failed three times: add one two", run.stdout)

    def test_a_family_it_does_not_know_fails(self):
        run, told, _ = self.packages("suse")
        self.assertNotEqual(run.returncode, 0)
        self.assertEqual(told, [])
        self.assertIn("unknown package family 'suse'", run.stdout)


class AlarmTest(unittest.TestCase):
    """The two alarm checks of linux-smoke-container.sh, with an app and a GStreamer that do as told."""

    SAYS = "echo \"** alarm_sound: GStreamer can't make playbin, so alarms are silent.\" >&2"

    def ask(self, function, app="", lacks="nothing"):
        script = (SCRIPTS / "linux-smoke-container.sh").read_text()
        functions = script[script.index("# The parts of GStreamer") : script.index("# A step of the session")]
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "app").write_text(f'#!/bin/sh\necho "$@" "$GST_PLUGIN_SYSTEM_PATH_1_0" >"$TOLD"\n{app}\n')
            (root / "gst-inspect-1.0").write_text('#!/bin/sh\n[ "$1" != "$LACKS" ]\n')
            for name in ("app", "gst-inspect-1.0"):
                (root / name).chmod(0o755)
            functions = functions.replace("/bundle/openastroara", str(root / "app"))
            run = subprocess.run(
                ["bash", "-c", f"set -euo pipefail\nsleep() {{ command sleep 0.05; }}\n{functions}\n{function}"],
                env={"PATH": f"{root}:/usr/bin:/bin", "seen": tmp, "LACKS": lacks, "TOLD": str(root / "told")},
                capture_output=True,
                text=True,
            )
            return run.returncode, run.stdout, (root / "told").read_text() if (root / "told").exists() else ""

    def test_a_missing_part_of_gstreamer_fails(self):
        self.assertEqual(self.ask("alarm_parts")[0], 0)
        for part in ("playbin", "audiopanorama", "pipewiresink"):
            with self.subTest(part=part):
                code, said, _ = self.ask("alarm_parts", lacks=part)
                self.assertEqual(code, 1)
                self.assertIn(f"::error::GStreamer can't make {part}", said)

    def test_an_app_that_says_why_it_is_silent_and_stays_passes(self):
        code, said, told = self.ask("silent_alarm", app=f"{self.SAYS}\nexec sleep 20")
        self.assertEqual((code, told), (0, "--smoke-planning --smoke-alarm /nowhere\n"), said)

    def test_an_app_that_ends_on_a_silent_alarm_fails(self):
        for app in ("exit 134", f"{self.SAYS}\nexit 134"):
            with self.subTest(app=app):
                code, said, _ = self.ask("silent_alarm", app=app)
                self.assertEqual(code, 1)
                self.assertIn("::error::the app ended by itself on an alarm", said)

    def test_an_app_that_does_not_say_why_it_is_silent_fails(self):
        code, said, _ = self.ask("silent_alarm", app="exec sleep 20")
        self.assertEqual(code, 1)
        self.assertIn("::error::the app did not say why its alarm is silent", said)

    def test_the_line_and_the_argument_looked_for_are_the_apps_own(self):
        client = REPO_ROOT / "client/openastroara_client"
        self.assertIn("\"alarm_sound: GStreamer can't make %s,", (client / "linux/runner/alarm_sound_look.cc").read_text())
        self.assertIn("args.contains('--smoke-alarm')", (client / "lib/main.dart").read_text())


class ScreenTest(unittest.TestCase):
    """The session of linux-smoke-container.sh with a weston and an app that do as told."""

    # Weston's socket stays behind when it is killed, as with the real one.
    WESTON = """
        import os, socket, sys, time
        door = socket.socket(socket.AF_UNIX)
        door.bind(os.environ["XDG_RUNTIME_DIR"] + "/wayland-smoke")
        door.listen()
        print("weston is up", flush=True)
        time.sleep(30)
    """

    def session(self, step="true"):
        """How it ended, what it printed, and the step, screen and socket of each start of the app."""
        script = (SCRIPTS / "linux-smoke-container.sh").read_text()
        functions = script[script.index("# A step of the session") : script.index('case "$1" in\n  install) shift')]
        steps = """
            grep() { return 1; }
            start() {
              alive=; for one in $screens; do ! kill -0 "$one" 2>/dev/null || alive="$alive+"; done
              screens="$screens $screen"
              python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).connect(sys.argv[1])' \\
                "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" && echo "$* ${alive:-alone}" >>"$TOLD"
              eval "$STEP"
            }
            screens=
            for name in installed planning silent_alarm closes; do eval "$name() { start $name \\"\\$@\\"; }"; done
        """
        # A short path: a socket's name has room for about 100 characters.
        with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
            root = Path(tmp)
            (root / "weston").write_text(f"#!{sys.executable}\n{textwrap.dedent(self.WESTON)}")
            (root / "weston").chmod(0o755)
            run = subprocess.run(
                ["bash", "-c", f"set -euo pipefail\n{functions}\n{textwrap.dedent(steps)}\nsession"],
                env={"PATH": f"{root}:{os.environ['PATH']}", "XDG_RUNTIME_DIR": tmp, "seen": tmp}
                | {"TOLD": str(root / "told"), "STEP": step},
                capture_output=True,
                text=True,
            )
            told = (root / "told").read_text().splitlines() if (root / "told").exists() else run.stderr
            return run.returncode, run.stdout, told

    def test_each_start_of_the_app_has_a_new_screen_to_itself(self):
        code, said, told = self.session()
        starts = ["installed", "planning", "silent_alarm", "closes window", "closes SIGTERM"]
        self.assertEqual((code, said, told), (0, "", [f"{start} alone" for start in starts]))

    def test_a_step_that_fails_says_if_the_screen_ended(self):
        ended = "::error::the screen (weston) ended by itself"
        code, said, told = self.session('[ "$*" != "closes window" ]')
        self.assertEqual((code, len(told)), (1, 5))
        self.assertIn("weston is up", said)
        self.assertNotIn(ended, said)
        code, said, told = self.session('[ "$*" != "closes window" ] || { kill -KILL "$screen"; sleep 0.5; false; }')
        self.assertEqual((code, len(told), said.count(ended)), (1, 5, 1))


class CloseTest(unittest.TestCase):
    """linux-smoke-close.py with an app that does as told, and a screen that only listens."""

    # It has a window and a sky, and ends with 0 at a press on the close button or a SIGTERM.
    APP = """
        import os, signal, socket, struct, subprocess, sys, time
        CLOSE = struct.pack("=II", 31, 8 << 16 | 1)
        def end(*_):
            {last}
            sys.exit({code})
        signal.signal(signal.SIGTERM, end)
        screen = socket.socket(socket.AF_UNIX)
        screen.connect(os.environ["WAYLAND_DISPLAY"])
        name = b"org.openastro.openastroara".ljust(28, b"\\0")
        screen.sendall(struct.pack("=III", 31, 40 << 16 | 3, 27) + name)
        time.sleep(0.2)
        {first}
        print("{said}", flush=True)
        if screen.recv(100) == CLOSE:
            end()
        sys.exit(9)
    """
    SAID = f"{close.UP}\\n** Message: {close.DRAWN}9.6 frames/s"

    def close(self, way="window", patience=20, **app):
        app = {"first": "", "last": "", "code": 0, "said": self.SAID} | app
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "app.py").write_text(textwrap.dedent(self.APP).format(**app))
            screen = socket.socket(socket.AF_UNIX)
            screen.bind(f"{tmp}/real")
            screen.listen()
            self.addCleanup(screen.close)
            before = {k: os.environ.get(k) for k in ("HOME", "XDG_RUNTIME_DIR", "WAYLAND_DISPLAY")}
            os.environ.update(HOME=tmp, XDG_RUNTIME_DIR=tmp, WAYLAND_DISPLAY="real")
            try:
                return close.faults(way, root / "log", [sys.executable, str(root / "app.py")], patience, after=2)
            finally:
                for name, value in before.items():
                    os.environ.pop(name) if value is None else os.environ.update({name: value})

    def test_an_app_that_ends_its_web_process_passes(self):
        for way in ("window", "SIGTERM"):
            with self.subTest(way=way):
                self.assertEqual(self.close(way), [])

    def test_a_web_process_that_took_itself_down_fails(self):
        faults = self.close(last=f"print('{close.ITSELF}', flush=True)")
        self.assertEqual(faults, ["window: the sky's web process was told to exit, which crashes on NVIDIA"])

    def test_an_app_that_ends_badly_or_takes_the_end_for_a_crash_fails(self):
        self.assertEqual(self.close("SIGTERM", code=3), ["SIGTERM: the app ended with 3"])
        marker = "f = os.environ['HOME'] + '/.config/openastroara'; os.makedirs(f); open(f + '/webkit-no-dmabuf', 'w')"
        for last in (f"print('{close.CRASHED}', flush=True)", marker):
            with self.subTest(last=last):
                self.assertEqual(self.close(last=last), ["window: the app took its own end of the web process for a crash"])

    @unittest.skipUnless(Path("/proc/self/stat").exists(), "needs Linux")
    def test_a_process_left_behind_fails(self):
        faults = self.close(first="subprocess.Popen(['sleep', '60'])")
        self.assertEqual(faults, ["window: a process of the app stayed behind"])

    def test_an_app_without_a_sky_or_that_ends_too_soon_fails(self):
        self.assertEqual(self.close(patience=1, said="no sky"), ["window: no window with a sky in it to close"])
        self.assertEqual(self.close(first="sys.exit(4)"), ["window: the app ended by itself with 4"])

    def test_the_press_never_lands_inside_a_message(self):
        with tempfile.TemporaryDirectory() as tmp:
            screen = socket.socket(socket.AF_UNIX)
            screen.bind(f"{tmp}/real")
            screen.listen()
            between = close.Between(f"{tmp}/between", f"{tmp}/real")
            app = socket.socket(socket.AF_UNIX)
            app.settimeout(5)
            app.connect(f"{tmp}/between")
            named = struct.pack("=I", 31) + close.SET_APP_ID
            app.sendall(named)
            for _ in range(3):
                between.step(0.2)
            server = screen.accept()[0]
            server.settimeout(5)
            self.assertEqual(server.recv(200), named)
            message = struct.pack("=III", 5, 12 << 16, 77)
            server.sendall(message + message[:6])
            between.step(0.2)
            between.press()
            server.sendall(message[6:])
            between.step(0.2)
            expected = message + struct.pack("=II", 31, 8 << 16 | 1) + message
            got = b""
            while len(got) < len(expected) and (more := app.recv(200)):
                got += more
            self.assertEqual(got, expected)
            for one in (app, server, screen, between):
                one.close()

    def test_the_smoke_closes_the_app_both_ways(self):
        script = (SCRIPTS / "linux-smoke-container.sh").read_text()
        session = script[script.index("session() {") :]
        for way in ("window", "SIGTERM"):
            self.assertIn(f" closes {way} || ok=\n", session)

    def test_the_lines_looked_for_are_the_ones_written(self):
        overlay = (REPO_ROOT / "client/openastroara_client/linux/runner/planetarium_overlay.cc").read_text()
        for line in (close.DRAWN, close.CRASHED + "%s; reloading "):
            self.assertIn(f'"{line}', overlay)
        for line in (close.UP, close.ITSELF):
            self.assertIn(f'"{line}\\n"', (SCRIPTS / "linux-smoke-exit.c").read_text())


class ContainerTest(unittest.TestCase):
    """linux-smoke.sh against a docker that writes down what it is told."""

    def smoke(self, fail="", times=99, packages=("openastroara-client_1_amd64.deb", "openastroara-client-1.x86_64.rpm")):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "bundle/lib").mkdir(parents=True)
            (root / "bundle/lib/libapp.so").write_bytes(b"--smoke-planning")
            (root / "packages").mkdir()
            for name in packages:
                (root / "packages" / name).touch()
            (root / "told").touch()
            (root / "bin").mkdir()
            docker = root / "bin/docker"
            docker.write_text(
                '#!/bin/sh\necho "$@" >>"$TOLD"\n[ "$1" = run ] && echo box\n'
                'for one in "$@"; do case "$one" in *:/stub:ro) ls -ld "${one%:/stub:ro}" >"$TOLD.stub";; esac; done\n'
                'case "$*" in *"${FAIL:-nothing at all}"*) [ "$(grep -c -e "$FAIL" "$TOLD")" -gt "$TIMES" ] || exit 1;; esac\nexit 0\n'
            )
            # The compiler and the pauses are not what is looked at.
            for command in docker, root / "bin/cc", root / "bin/sleep":
                if command != docker:
                    command.write_text("#!/bin/sh\nexit 0\n")
                command.chmod(0o755)
            run = subprocess.run(
                [str(SCRIPTS / "linux-smoke.sh"), "debian", "ubuntu:24.04", str(root / "bundle"), str(root / "packages")],
                env={**os.environ, "PATH": f"{root / 'bin'}:{os.environ['PATH']}", "TOLD": str(root / "told"), "FAIL": fail}
                | {"TIMES": str(times), "TMPDIR": tmp},
                capture_output=True,
                text=True,
            )
            self.stub = (root / "told.stub").read_text() if (root / "told.stub").exists() else ""
            return run.returncode, (root / "told").read_text().splitlines()

    def test_the_app_starts_as_a_plain_user_after_the_network_is_cut(self):
        code, told = self.smoke()
        self.assertEqual(code, 0)
        self.assertEqual([t.split()[0] for t in told], ["pull", "run", "exec", "network", "exec", "exec", "rm"])
        self.assertRegex(told[1], r" --volume \S+/packages:/packages:ro ")
        self.assertEqual(
            told[2], "exec box /smoke/linux-smoke-container.sh install debian ubuntu:24.04 /packages/openastroara-client_1_amd64.deb "
            + " ".join(runtime.packages(runtime.RUNNING.read_text(), "debian", optional=True)),
        )
        self.assertEqual(told[3], "network disconnect bridge box")
        self.assertEqual(told[4], "exec box /smoke/linux-smoke-container.sh probes")
        self.assertEqual(told[5], "exec --user smoke box /smoke/linux-smoke-container.sh run")

    def test_the_plain_user_can_read_the_libraries_it_starts_the_app_with(self):
        self.smoke()
        self.assertTrue(self.stub.startswith("drwxr-xr-x"), self.stub)

    def test_a_folder_without_the_one_package_of_the_family_fails_at_once(self):
        for packages in ((), ("openastroara-client-1.x86_64.rpm",), ("openastroara-client_1_amd64.deb", "openastroara-client_2_amd64.deb")):
            with self.subTest(packages=packages):
                code, told = self.smoke(packages=packages)
                self.assertNotEqual(code, 0)
                self.assertEqual(told, [])

    def test_no_package_of_the_smoke_is_a_password_store(self):
        script = (SCRIPTS / "linux-smoke-container.sh").read_text()
        named = script + " ".join(p for family in runtime.FAMILIES for p in runtime.packages(runtime.RUNNING.read_text(), family))
        for store in ("gnome-keyring", "kwallet"):
            self.assertNotIn(store, named)

    def test_a_failure_in_the_container_fails_and_leaves_no_container(self):
        for part in (" install ", "disconnect", "container.sh probes", "container.sh run"):
            with self.subTest(part=part):
                code, told = self.smoke(fail=part)
                self.assertNotEqual(code, 0)
                self.assertEqual(told[-1], "rm --force box")

    def test_an_image_that_does_not_come_at_once_is_asked_for_again(self):
        code, told = self.smoke(fail="pull --quiet ubuntu:24.04", times=2)
        self.assertEqual(code, 0)
        self.assertEqual([t.split()[0] for t in told[:4]], ["pull", "pull", "pull", "run"])


if __name__ == "__main__":
    unittest.main()
