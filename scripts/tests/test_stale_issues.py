#!/usr/bin/env python3
"""Runs the built-in cases of scripts/stale-issues.py: which issues it marks, unmarks and closes.

Run from the repo root:

    python3 -m unittest discover -s scripts/tests -v
"""

from __future__ import annotations

import subprocess
import sys
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "stale-issues.py"


class StaleIssuesTest(unittest.TestCase):
    def test_self_test_passes(self):
        r = subprocess.run([sys.executable, str(SCRIPT), "--self-test"], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("all cases passed", r.stdout)


if __name__ == "__main__":
    unittest.main()
