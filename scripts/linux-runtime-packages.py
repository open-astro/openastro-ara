#!/usr/bin/env python3
"""The packages a built Linux client needs, from the table in docs/RUNNING.md.

  linux-runtime-packages.py debian|fedora|arch [optional]

prints them on one line: those the app needs, or with "optional" those of the
rows marked "(optional)", without which it starts too. packaging/client/build.sh
writes the first into the Linux packages as what they depend on, and the second
as what they recommend (#1203). docs/RUNNING.md says which mistakes in the table
CI notices.

A cell names each package in backticks. `a-{b,c}` is two packages. A name that
starts with `-` is an ending for some desktops and is left out, and "same" is the
Debian/Ubuntu cell.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

RUNNING = Path(__file__).resolve().parents[1] / "docs" / "RUNNING.md"
HEAD = ["Need", "Debian/Ubuntu", "Fedora", "Arch"]
FAMILIES = {"debian": 1, "fedora": 2, "arch": 3}


def cells(line: str) -> list[str]:
    return [c.strip() for c in line.strip().strip("|").split("|")]


def packages(text: str, family: str, optional: bool = False) -> list[str]:
    lines = text.splitlines()
    heads = [i for i, line in enumerate(lines) if cells(line) == HEAD]
    if len(heads) != 1:
        raise ValueError(f"docs/RUNNING.md has {len(heads)} tables headed {' | '.join(HEAD)}, not one")
    found = []
    for line in lines[heads[0] + 2 :]:
        if not line.strip().startswith("|"):
            break
        row = cells(line)
        if len(row) != len(HEAD):
            raise ValueError(f"not {len(HEAD)} cells: {line.strip()}")
        if ("(optional)" in row[0]) != optional:
            continue
        cell = row[1] if row[FAMILIES[family]] == "same" else row[FAMILIES[family]]
        named = [n for n in re.findall(r"`([^`]+)`", cell) if not n.startswith("-")]
        if not named:
            raise ValueError(f"no package named for {family} under {row[0]!r}")
        for name in named:
            many = re.fullmatch(r"(.*)\{([^}]*)\}(.*)", name)
            found += [many[1] + part + many[3] for part in many[2].split(",")] if many else [name]
    for name in found:
        if not re.fullmatch(r"[a-z0-9][a-z0-9.+-]*", name):
            raise ValueError(f"not a package name: {name!r}")
    if not found:
        raise ValueError(f"the table has no {'optional' if optional else 'needed'} package for {family}")
    return found


def main(argv: list[str]) -> int:
    if not argv or argv[0] not in FAMILIES or argv[1:] not in ([], ["optional"]):
        print(__doc__, file=sys.stderr)
        return 2
    try:
        print(*packages(RUNNING.read_text(), argv[0], optional=len(argv) == 2))
    except ValueError as why:
        print(f"::error::{why}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
