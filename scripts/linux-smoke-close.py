#!/usr/bin/env python3
"""Close the app while its sky is up, and look at how it went (#1204).

  linux-smoke-close.py window|SIGTERM|SIGINT <log> <program> <argument>...

The app has to end with 0, take WebKit's processes along, and end the sky's web process
outright: told to exit, that one crashes in NVIDIA's driver and the desktop shows a crash
report. linux-smoke-exit.c, loaded by the caller with LD_PRELOAD, says which it was.
HOME has to be a new, empty folder. Prints one line for every fault and exits 1 if there is
any. It runs with python3-minimal too, which has no shutil.

A screen without a monitor has nobody to press a window's close button. So the app talks to
the screen through this program, which passes everything on and says at the right moment, as
the screen would, that the button was pressed.
"""

from __future__ import annotations

import os
import selectors
import signal
import socket
import struct
import subprocess
import sys
import time
from pathlib import Path

APP_ID = b"org.openastro.openastroara\0"
# xdg_toplevel.set_app_id with that text: 3 is the request's number, and the window's own
# number is in the four bytes before this.
_TEXT = struct.pack("=I", len(APP_ID)) + APP_ID.ljust(-(-len(APP_ID) // 4) * 4, b"\0")
SET_APP_ID = struct.pack("=I", (8 + len(_TEXT)) << 16 | 3) + _TEXT
CLOSE = 1  # xdg_toplevel.close, an event without arguments

DRAWN = "planetarium_overlay: sky "  # with ARA_OVERLAY_DEBUG=1, once the sky has moved for a second
UP = "smoke: the web process is up"  # these two from linux-smoke-exit.c
ITSELF = "smoke: the web process took itself down"
CRASHED = "planetarium_overlay: WebKit web process crashed"


def whole_messages(data: bytes) -> int:
    """How many bytes of [data] are complete Wayland messages."""
    at = 0
    while at + 8 <= len(data):
        size = struct.unpack_from("=I", data, at + 4)[0] >> 16
        if at + size > len(data):
            break
        at += size
    return at


class Between:
    """Passes on what the app and the screen say to each other."""

    def __init__(self, listen: str, screen: str):
        self.screen, self.window, self.app = screen, None, None
        self.door = socket.socket(socket.AF_UNIX)
        self.door.bind(listen)
        self.door.listen()
        self.wait = selectors.DefaultSelector()
        self.wait.register(self.door, selectors.EVENT_READ)

    def step(self, seconds: float) -> None:
        for key, _ in self.wait.select(seconds):
            if key.fileobj is self.door:
                app, screen = self.door.accept()[0], socket.socket(socket.AF_UNIX)
                screen.connect(self.screen)
                self.wait.register(app, selectors.EVENT_READ, [screen, b"", False])
                self.wait.register(screen, selectors.EVENT_READ, [app, b"", True])
            elif key.fileobj.fileno() >= 0:  # not closed a moment ago, in this same round
                self.pass_on(key.fileobj, key.data)

    def pass_on(self, source: socket.socket, line: list) -> None:
        target, rest, from_screen = line
        fds = []
        try:
            data, fds, _, _ = socket.recv_fds(source, 65536, 64)
            if data:
                data = rest + data
                # Whole messages only, so that press() never lands inside one.
                end = whole_messages(data)
                if not from_screen and self.window is None and (at := data.find(SET_APP_ID, 4)) >= 0:
                    self.window, self.app = data[at - 4 : at], source
                line[1] = data[end:]
                sent = socket.send_fds(target, [data[:end]], fds) if end or fds else 0
                target.sendall(data[sent:end])
                return
        except OSError:
            pass  # one of the two is gone
        finally:
            for fd in fds:
                os.close(fd)
        for end in (source, target):
            self.wait.unregister(end)
            end.close()

    def press(self) -> None:
        self.app.sendall(self.window + struct.pack("=I", 8 << 16 | CLOSE))

    def close(self) -> None:
        for key in list(self.wait.get_map().values()):
            key.fileobj.close()
        self.wait.close()


def family(pid: int) -> set[int]:
    """[pid]'s processes that still run, and theirs."""
    parents = {}
    for stat in Path("/proc").glob("[0-9]*/stat"):
        try:
            state, parent = stat.read_text().rpartition(")")[2].split()[:2]
        except OSError:
            continue
        if state != "Z":
            parents[int(stat.parent.name)] = int(parent)
    found = {pid}
    while more := {child for child, parent in parents.items() if parent in found} - found:
        found |= more
    return found - {pid}


def running(pid: int) -> bool:
    try:
        return Path(f"/proc/{pid}/stat").read_text().rpartition(")")[2].split()[0] != "Z"
    except OSError:
        return False


def faults(way: str, log: Path, command: list[str], patience: float = 60, after: float = 10) -> list[str]:
    said = lambda: log.read_text(errors="replace")
    home = os.environ["HOME"]
    # A path without a slash belongs to XDG_RUNTIME_DIR; join leaves the others as they are.
    screen = os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ["WAYLAND_DISPLAY"])
    between = Between(f"{home}/screen", screen)
    env = {**os.environ, "WAYLAND_DISPLAY": f"{home}/screen", "ARA_OVERLAY_DEBUG": "1"}
    with log.open("wb") as out:
        app = subprocess.Popen(command, env=env, stdout=out, stderr=out)

    def until(done, seconds: float) -> bool:
        end = time.monotonic() + seconds
        while not done():
            if time.monotonic() > end:
                return False
            between.step(0.1)
        return True

    children = set()
    try:
        until(lambda: app.poll() is not None or DRAWN in said(), patience)
        if app.poll() is not None:
            return [f"{way}: the app ended by itself with {app.returncode}"]
        if DRAWN not in said() or UP not in said() or between.window is None:
            return [f"{way}: no window with a sky in it to close"]
        children = family(app.pid)
        if way == "window":
            between.press()
        else:
            app.send_signal(signal.Signals[way])
        if not until(lambda: app.poll() is not None, 20):
            return [f"{way}: the app was still there after 20 s"]
        found = [f"{way}: the app ended with {app.returncode}"] if app.returncode != 0 else []
        if not until(lambda: not any(map(running, children)), after):
            found.append(f"{way}: a process of the app stayed behind")
        if ITSELF in said():
            found.append(f"{way}: the sky's web process was told to exit, which crashes on NVIDIA")
        if CRASHED in said() or list(Path(home).rglob("webkit-no-dmabuf")):
            found.append(f"{way}: the app took its own end of the web process for a crash")
        return found
    finally:
        if app.poll() is None:
            app.kill()
        app.wait()
        between.close()
        for pid in filter(running, children):
            os.kill(pid, signal.SIGKILL)


if __name__ == "__main__":
    wrong = faults(sys.argv[1], Path(sys.argv[2]), sys.argv[3:])
    for one in wrong:
        print(f"::error::{one}")
    if not wrong:
        print(f"The app closes cleanly ({sys.argv[1]}).")
    sys.exit(bool(wrong))
