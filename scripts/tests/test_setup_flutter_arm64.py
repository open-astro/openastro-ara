"""packaging/client/windows/setup-flutter-arm64.sh: the Flutter that builds the Windows app for ARM64 (#2400)."""

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
SCRIPT = REPO_ROOT / "packaging" / "client" / "windows" / "setup-flutter-arm64.sh"


class SetupFlutterArm64Test(unittest.TestCase):
    def run_script(self, tmp, version, commit):
        """Runs it with a fake internet, where the tag of every version is [commit]."""
        bin_dir = Path(tmp) / "bin"
        bin_dir.mkdir()
        (bin_dir / "python").symlink_to(sys.executable)
        releases = {"releases": [{"version": "3.50.4", "hash": "aaa"}, {"version": "3.50.4", "hash": "aaa"},
                                 {"version": "3.50.3", "hash": "bbb"}]}
        for name, body in (("curl", f"echo '{json.dumps(releases)}'"),
                           ("git", f'echo "$*" >> "{tmp}/git.log"; case "$*" in *rev-parse*) echo {commit};; esac'),
                           ("cygpath", 'echo "win:$2"')):
            (bin_dir / name).write_text(f"#!/bin/sh\n{body}\n")
            (bin_dir / name).chmod(0o755)
        path = Path(tmp) / "path"
        path.touch()
        r = subprocess.run(["bash", str(SCRIPT), version, f"{tmp}/flutter"], capture_output=True, text=True,
                           env={"PATH": f"{bin_dir}:/usr/bin:/bin", "GITHUB_PATH": str(path)})
        return r, path.read_text()

    def test_the_flutter_of_the_version_is_used_only_when_it_is_the_released_commit(self):
        for version, commit, used in (("3.50.4", "aaa", True), ("3.50.4", "ccc", False), ("3.50.3", "aaa", False),
                                      ("9.9.9", "aaa", False)):
            with self.subTest(version=version, commit=commit), tempfile.TemporaryDirectory() as tmp:
                r, path = self.run_script(tmp, version, commit)
                self.assertEqual(r.returncode == 0, used, r.stderr)
                self.assertEqual(path, f"win:{tmp}/flutter/bin\n" if used else "")
                self.assertIn(f" -b {version} https://github.com/flutter/flutter.git ", (Path(tmp) / "git.log").read_text())

    def test_each_build_for_arm64_gets_its_flutter_from_this_script(self):
        for workflow in ("ci.yml", "release.yml"):
            text = (REPO_ROOT / ".github" / "workflows" / workflow).read_text()
            self.assertIn("run: packaging/client/windows/setup-flutter-arm64.sh ", text)
            self.assertNotIn("github.com/flutter/flutter", text)


if __name__ == "__main__":
    unittest.main()
