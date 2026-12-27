#!/usr/bin/env python3
"""What the Linux smoke saw (#1202, #1203): is the app that started a working one?

scripts/linux-smoke-container.sh starts the app in a container and leaves in
one folder what it saw; this decides.

  check-linux-smoke.py libraries <folder>  nothing the bundle links to is missing, and
                                           an error thrown in a plugin can be caught
  check-linux-smoke.py probes <folder>     the app gives the right reason for how WebKit draws
  check-linux-smoke.py installed <folder>  the log of the app from the package is right
  check-linux-smoke.py drawn <folder>      the picture is there (says nothing: asked until it is)
  check-linux-smoke.py result <folder>     the app's log and picture are right
  check-linux-smoke.py has-start <bundle>  the bundle knows --smoke-planning
  check-linux-smoke.py no-start <bundle>   it does not: the app people get must not

Each prints one line for every fault and exits 1 if there is any. The folder holds:

  ldd.txt      `ldd` of every program and library in the package
  unwind.txt   the loader's lines on the _Unwind_* functions (LD_DEBUG=bindings)
  probe-*.txt  what the app said on a computer with an empty folder for graphics cards,
               with a card that refuses a buffer, and with that card and the user's
               own WEBKIT_DISABLE_DMABUF_RENDERER
  installed.log  all the app from the package printed, with WAYLAND_DEBUG=client
  app.log      the same of the smoke build, with ARA_OVERLAY_DEBUG=1 too
  picture.png  the screen, from weston-screenshooter

The app's lines that are looked for are written by
client/openastroara_client/linux/runner/planetarium_overlay.cc and explained in
docs/RUNNING.md. Whoever rewords one changes it here too.
"""

from __future__ import annotations

import re
import struct
import sys
import zlib
from pathlib import Path

APP_ID = 'set_app_id("org.openastro.openastroara")'
SAID = (
    "planetarium_overlay: Wayland display, using a subsurface",
    # The containers have no GPU, so WebKit must have been told so.
    "planetarium_overlay: no DRM render node is present, setting WEBKIT_DISABLE_DMABUF_RENDERER=1",
)
# A headless Weston before version 14 (Ubuntu 24.04) has no keyboard and no pointer to offer,
# and GDK complains of that each time a widget asks for them.
NO_SEAT = "gdk_seat_get_keyboard: assertion 'GDK_IS_SEAT (seat)' failed"
START = b"smoke-planning"

# In each probe the app has no screen, says so and ends: past its choice for WebKit.
ENDED = "cannot open display"
REFUSED = "smoke: gbm_bo_create refused"  # from linux-smoke-gbm.c
CHOICE = re.compile(r"planetarium_overlay: .*setting \w+=.*")
PROBES = {
    "empty": [SAID[1]],
    "refused": ["planetarium_overlay: no DRM render node can back a GBM buffer, setting WEBKIT_DISABLE_DMABUF_RENDERER=1"],
    "preset": [],
}

# The sky's page has a row of buttons and a clock at its top, which are there
# with no sky under them too: that part does not count.
PAGE_BAR = 0.15
GRID = 8


def missing_libraries(ldd: str) -> list[str]:
    if "libflutter_linux_gtk.so" not in ldd:
        return ["ldd.txt does not list the bundle's libraries, so nothing was checked"]
    lost = sorted(set(re.findall(r"^\s*(\S+) => not found", ldd, re.M)))
    lost += sorted(set(re.findall(r"version `(\S+)' not found", ldd)))
    return [f"a library is missing with only the runtime packages installed: {name}" for name in lost]


def unwind_faults(bindings: str) -> list[str]:
    """Flutter's library exports some of the _Unwind_* functions. If C++ gets
    those in place of libgcc_s's, a thrown error ends the app though the plugin
    catches it: see linux/runner/CMakeLists.txt."""
    found = re.findall(r"binding file (\S+) \[\d+\] to (\S+) \[\d+\]: normal symbol `(_Unwind_\w+)'", bindings)
    if not any("libstdc++" in user and name == "_Unwind_RaiseException" for user, _, name in found):
        return ["unwind.txt does not say where C++ gets _Unwind_RaiseException, so nothing was checked"]
    wrong = sorted({(name, Path(source).name) for _, source, name in found if not Path(source).name.startswith("libgcc_s.so")})
    return [f"an error in a plugin ends the app: {name} comes from {source}, not from libgcc_s" for name, source in wrong]


def log_faults(log: str) -> list[str]:
    faults = []
    if APP_ID not in log:
        faults.append(f"the window never said its app id on the Wayland connection: {APP_ID}")
    faults += [f"the app did not log: {line}" for line in SAID if line not in log]
    for line in log.splitlines():
        overlay = re.search(r"(WARNING|CRITICAL) \*\*:.*planetarium_overlay:", line)
        gdk = "Gdk-CRITICAL" in line and NO_SEAT not in line
        if overlay or gdk:
            faults.append(f"the app logged a fault: {line.strip()}")
    return faults


def probe_faults(name: str, said: str) -> list[str]:
    if ENDED not in said:
        return [f"probe {name}: the app did not get past its choice for WebKit, so nothing was checked"]
    if name == "refused" and REFUSED not in said:
        return [f"probe {name}: the app never asked the card for a buffer, so nothing was checked"]
    chose = CHOICE.findall(said)
    if chose != PROBES[name]:
        return [f"probe {name}: the app logged {chose or 'no choice'}, not {PROBES[name] or 'no choice'}"]
    return []


def read_png(data: bytes) -> tuple[int, int, int, bytes]:
    """Width, height, bytes per pixel and the pixels of an 8-bit RGB or RGBA PNG."""
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    at, packed, header = 8, b"", None
    while at + 8 <= len(data):
        size, kind = struct.unpack(">I4s", data[at : at + 8])
        body = data[at + 8 : at + 8 + size]
        at += size + 12
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            packed += body
    if header is None or header[2] != 8 or header[3] not in (2, 6) or header[6]:
        raise ValueError(f"not a plain 8-bit RGB or RGBA picture: {header}")
    width, height = header[:2]
    px = 3 if header[3] == 2 else 4
    stride = width * px
    raw = zlib.decompress(packed)
    if len(raw) != height * (stride + 1):
        raise ValueError("the picture is cut short")
    out, above = bytearray(), bytearray(stride)
    for y in range(height):
        start = y * (stride + 1)
        how, row = raw[start], bytearray(raw[start + 1 : start + 1 + stride])
        if how == 1:
            for i in range(px, stride):
                row[i] = (row[i] + row[i - px]) & 255
        elif how == 2:
            row = bytearray((a + b) & 255 for a, b in zip(row, above))
        elif how == 3:
            for i in range(stride):
                left = row[i - px] if i >= px else 0
                row[i] = (row[i] + ((left + above[i]) >> 1)) & 255
        elif how == 4:
            for i in range(stride):
                left, corner = (row[i - px], above[i - px]) if i >= px else (0, 0)
                up = above[i]
                dl, du, dc = abs(up - corner), abs(left - corner), abs(left + up - 2 * corner)
                row[i] = (row[i] + (left if dl <= du and dl <= dc else up if du <= dc else corner)) & 255
        elif how:
            raise ValueError(f"unknown PNG filter {how}")
        out += row
        above = row
    return width, height, px, bytes(out)


def drawn_share(picture, rect, columns=GRID, rows=GRID) -> float:
    """How much of [rect] has something in it: the share of its tiles with more
    than a few colours in them."""
    width, _, px, pixels = picture
    left, top, w, h = rect
    full = 0
    for r in range(rows):
        for c in range(columns):
            x0, x1 = left + c * w // columns, left + (c + 1) * w // columns
            colours = set()
            for y in range(top + r * h // rows, top + (r + 1) * h // rows, 2):
                line = (y * width + x0) * px
                colours.update(pixels[i : i + 3] for i in range(line, line + (x1 - x0) * px, 2 * px))
            full += len(colours) > 4
    return full / (columns * rows)


def picture_faults(log: str, png: bytes) -> list[str]:
    """The picture shows the app's own bars and, in the sky's place, a sky."""
    try:
        picture = read_png(png)
    except (ValueError, zlib.error) as why:
        return [f"the picture can't be read: {why}"]
    width, height = picture[:2]
    places = re.findall(r"planetarium_overlay: setBounds (\d+),(\d+) (\d+)x(\d+) \(visible 1\)", log)
    if not places:
        return ["the app never showed the sky, so it did not open Planning"]
    x, y, w, h = map(int, places[-1])
    if w < 200 or h < 200 or y < 20 or x + w > width or y + h > height:
        return [f"the sky stands at {x},{y} {w}x{h}, which does not fit a {width}x{height} screen"]
    faults = []
    bars = drawn_share(picture, (0, 0, width, y), columns=16, rows=2)
    if bars < 0.25:
        faults.append(f"the app's top bar is blank ({bars:.0%} of it has something in it)")
    bar = int(h * PAGE_BAR)
    sky = drawn_share(picture, (x, y + bar, w, h - bar))
    if sky < 0.5:
        faults.append(f"the sky is blank ({sky:.0%} of it has something in it)")
    return faults


def start_faults(bundle: Path, wanted: bool) -> list[str]:
    if not (bundle / "lib" / "libapp.so").is_file():
        return [f"{bundle} is no built app: it has no lib/libapp.so"]
    knows = [str(f.relative_to(bundle)) for f in sorted(bundle.rglob("*")) if f.is_file() and START in f.read_bytes()]
    if wanted and not knows:
        return [f"{bundle} was not built with --dart-define=ARA_SMOKE=true: --smoke-planning is not in it"]
    if knows and not wanted:
        return [f"the release bundle contains the CI start --smoke-planning, in {', '.join(knows)}"]
    return []


def faults_of(what: str, folder: Path) -> list[str]:
    if what in ("has-start", "no-start"):
        return start_faults(folder, wanted=what == "has-start")
    if what == "libraries":
        seen = [(folder / name).read_text(errors="replace") for name in ("ldd.txt", "unwind.txt")]
        return missing_libraries(seen[0]) + unwind_faults(seen[1])
    if what == "probes":
        return [f for name in PROBES for f in probe_faults(name, (folder / f"probe-{name}.txt").read_text(errors="replace"))]
    if what == "installed":
        return log_faults((folder / "installed.log").read_text(errors="replace"))
    log = (folder / "app.log").read_text(errors="replace")
    picture = folder / "picture.png"
    png = picture.read_bytes() if picture.exists() else b""
    return (log_faults(log) if what == "result" else []) + picture_faults(log, png)


def main(argv: list[str]) -> int:
    if len(argv) != 2 or argv[0] not in ("libraries", "probes", "installed", "drawn", "result", "has-start", "no-start"):
        print(__doc__, file=sys.stderr)
        return 2
    faults = faults_of(argv[0], Path(argv[1]))
    if argv[0] != "drawn":
        for fault in faults:
            print(f"::error::{fault}")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
