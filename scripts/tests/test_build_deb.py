#!/usr/bin/env python3
"""Tests for packaging/build-deb.sh: the control file and the sky catalogs of the package it builds.

Run from the repo root:

    python3 -m unittest discover -s scripts/tests -v

Each case builds a real, tiny .deb from a stand-in publish folder. The sky
catalogs are left out (an empty seed manifest), are one local file, or come from
a server of the case's own on this computer, so nothing comes from the network.
"""

from __future__ import annotations

import hashlib
import http.server
import os
import shutil
import subprocess
import tempfile
import threading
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

    def run_build(self, version: str) -> subprocess.CompletedProcess[str]:
        return subprocess.run(["bash", str(self.root / "packaging" / "build-deb.sh"), str(self.publish), version,
                               str(self.root / "dist")], env=self.env, capture_output=True, text=True)

    def build(self, version: str) -> Path:
        r = self.run_build(version)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        return self.root / "dist" / f"openastroara-server_{version}_arm64.deb"

    def field(self, deb: Path, name: str) -> str:
        return subprocess.run(["dpkg-deb", "-f", str(deb), name], check=True, capture_output=True, text=True).stdout.strip()

    def catalog(self, body: bytes, sha: str, answers: list[int]) -> list[int]:
        """One star catalog on a server that gives [answers] in turn, then the
        file; 0 is a connection cut without an answer. The real curl asks, but
        with a pause of 1 s between its tries."""
        left, asked = list(answers), []

        class Site(http.server.BaseHTTPRequestHandler):
            def do_GET(self) -> None:
                code = left.pop(0) if left else 200
                asked.append(code)
                if code == 0:
                    self.connection.close()
                    return
                self.send_response(code)
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)

            def log_message(self, *args: object) -> None:
                pass

        site = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Site)
        threading.Thread(target=site.serve_forever, daemon=True).start()
        self.addCleanup(site.server_close)
        self.addCleanup(site.shutdown)
        (self.root / "packaging" / "seed-manifest.tsv").write_text(
            f"stars\thttp://127.0.0.1:{site.server_port}/stars.csv\t{sha}\n")
        stub = self.root / "bin" / "curl"
        stub.write_text(f'#!/bin/sh\nexec "{shutil.which("curl")}" "$@" --retry-delay 1\n')
        stub.chmod(0o755)
        return asked

    def test_a_catalog_whose_server_fails_for_a_while_still_gets_in(self) -> None:
        asked = self.catalog(b"sirius", hashlib.sha256(b"sirius").hexdigest(), [503, 0, 502, 503, 503])
        out = self.root / "unpacked"
        subprocess.run(["dpkg-deb", "-x", str(self.build("1.0.0")), str(out)], check=True)
        self.assertEqual((out / "opt/openastroara/seed-data/stars/stars.csv").read_bytes(), b"sirius")
        self.assertEqual(asked, [503, 0, 502, 503, 503, 200])

    def test_a_catalog_with_another_checksum_ends_the_build(self) -> None:
        self.catalog(b"not sirius", hashlib.sha256(b"sirius").hexdigest(), [])
        r = self.run_build("1.0.0")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("sha256 mismatch", r.stderr)
        self.assertEqual(list((self.root / "dist").glob("*.deb")), [])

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

    def one_catalog(self, text: str) -> tuple[Path, Path]:
        """A manifest with one catalog that holds `text`: (the file it is downloaded from, its kept copy)."""
        source = self.root / "stars.csv"
        source.write_text(text)
        sha = hashlib.sha256(text.encode()).hexdigest()
        (self.root / "packaging" / "seed-manifest.tsv").write_text(f"stars\t{source.as_uri()}\t{sha}\n")
        self.env["SEED_CACHE_DIR"] = str(self.root / "kept")
        return source, self.root / "kept" / sha

    def packaged_catalog(self, deb: Path) -> str:
        out = self.root / "unpacked"
        subprocess.run(["dpkg-deb", "-x", str(deb), str(out)], check=True)
        return (out / "opt" / "openastroara" / "seed-data" / "stars" / "stars.csv").read_text()

    def test_a_kept_catalog_needs_no_download(self) -> None:
        source, _ = self.one_catalog("Vega")
        self.build("1.0.0")
        source.unlink()
        self.assertEqual(self.packaged_catalog(self.build("1.0.1")), "Vega")

    def test_a_damaged_kept_catalog_is_downloaded_again(self) -> None:
        _, kept = self.one_catalog("Vega")
        kept.parent.mkdir()
        kept.write_text("Ve")
        self.assertEqual(self.packaged_catalog(self.build("1.0.0")), "Vega")
        self.assertEqual(kept.read_text(), "Vega")

    def test_a_wrong_download_is_refused_and_not_kept(self) -> None:
        source, kept = self.one_catalog("Vega")
        source.write_text("not the catalog")
        r = self.run_build("1.0.0")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("sha256 mismatch", r.stderr)
        self.assertFalse(kept.exists())


if __name__ == "__main__":
    unittest.main()
