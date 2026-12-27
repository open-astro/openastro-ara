#!/usr/bin/env python3
"""Tests for packaging/build-deb.sh: the control file of the package it builds.

Run from the repo root:

    python3 -m unittest discover -s scripts/tests -v

Each case builds a real, tiny .deb from a stand-in publish folder. The star
catalogs are left out (an empty seed manifest), so nothing is downloaded.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent.parent


@unittest.skipUnless(shutil.which("dpkg-deb"), "needs dpkg-deb")
class BuildDebTest(unittest.TestCase):
    def setUp(self) -> None:
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        shutil.copytree(REPO_ROOT / "packaging", self.root / "packaging")
        (self.root / "packaging" / "seed-manifest.tsv").write_text("# no catalogs\n")
        for doc in ("LICENSE.txt", "NOTICE.md", "3rd-party-licenses.txt"):
            shutil.copy(REPO_ROOT / doc, self.root)
        self.publish = self.root / "publish"
        self.publish.mkdir()
        for name, size in (("OpenAstroAra.Server", 3_000_001), ("astap_cli", 1024), ("liberfa.so", 1), ("libsupernovas.so", 1025)):
            (self.publish / name).write_bytes(b"x" * size)
            (self.publish / name).chmod(0o755)
        # The licence check needs the .NET SDK and the whole repository; it has its own CI step.
        stubs = self.root / "bin"
        stubs.mkdir()
        (stubs / "python3").write_text("#!/bin/sh\nexit 0\n")
        (stubs / "python3").chmod(0o755)
        self.env = {**os.environ, "PATH": f"{stubs}:{os.environ['PATH']}"}

    def build(self, version: str) -> Path:
        r = subprocess.run(["bash", str(self.root / "packaging" / "build-deb.sh"), str(self.publish), version,
                            str(self.root / "dist")], env=self.env, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        return self.root / "dist" / f"openastroara-server_{version}_arm64.deb"

    def field(self, deb: Path, name: str) -> str:
        return subprocess.run(["dpkg-deb", "-f", str(deb), name], check=True, capture_output=True, text=True).stdout.strip()

    def test_installed_size_is_what_the_package_puts_on_the_disk(self) -> None:
        deb = self.build("1.0.0")
        out = self.root / "unpacked"
        subprocess.run(["dpkg-deb", "-x", str(deb), str(out)], check=True)
        kib = 0
        for folder, _, files in os.walk(out):
            kib += 1 + sum(-(-os.path.getsize(os.path.join(folder, f)) // 1024) for f in files)
        self.assertGreater(kib, 2930)  # the stand-in server alone
        self.assertEqual(self.field(deb, "Installed-Size"), str(kib))

    def test_the_package_brings_what_a_minimal_debian_does_not_have(self) -> None:
        # postinst runs adduser. libSkiaSharp.so, which makes every image preview, needs fontconfig.
        needs = {d.split()[0] for d in self.field(self.build("1.0.0"), "Depends").split(", ")}
        self.assertLessEqual({"adduser", "libfontconfig1", "libcfitsio10"}, needs)

    def test_the_package_holds_the_version_it_was_built_for(self) -> None:
        self.assertEqual(self.field(self.build("1.0.0~beta1"), "Version"), "1.0.0~beta1")


if __name__ == "__main__":
    unittest.main()
