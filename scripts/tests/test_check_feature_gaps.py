#!/usr/bin/env python3
"""Tests for scripts/check-feature-gaps.py.

Run from the repo root:

    python3 -m unittest discover -s scripts/tests -v

Each case builds a small git repository with a feature list on its base commit
and another in the working tree, and runs the script as CI does.
"""

from __future__ import annotations

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent.parent
LIST = "client/openastroara_client/lib/features/feature_list.dart"

HEAD = "class Gap extends Entry {\n  const Gap(this.why);\n}\n\nconst features = <Feature>[\n"
WAY = "Way(['Stats'], shows: 'Totals')"
GAP = "Gap('Only in the full settings pages.')"


BY_ITSELF = "ByItself(\n      'it rains',\n      provenBy: 'test/a_test.dart',\n      test: 'rain shows',\n    )"


def feature(name, simple=WAY, full=WAY, phone=None, covers=None):
    middle = "    phone: %s,\n" % phone if phone else ""
    end = "    covers: %s,\n" % covers if covers else ""
    return "  Feature(\n    %s,\n    simple: %s,\n%s    full: %s,\n%s  ),\n" % (name, simple, middle, full, end)


def features(*items):
    return HEAD + "".join(items) + "];\n"


class CheckFeatureGapsTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.repo = Path(tmp.name)
        (self.repo / "scripts").mkdir()
        for name in ("check-feature-gaps.py", "check-falsified-by.py", "merge-down.py"):
            shutil.copy(REPO_ROOT / "scripts" / name, self.repo / "scripts" / name)
        self.git("init", "-q", "-b", "master")
        self.git("config", "user.email", "t@example.com")
        self.git("config", "user.name", "t")

    def git(self, *args):
        subprocess.run(["git", "-C", str(self.repo), *args], check=True, capture_output=True)

    def write(self, text):
        path = self.repo / LIST
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def run_check(self, base, head):
        if base is not None:
            self.write(base)
        self.git("add", ".")
        self.git("commit", "-q", "-m", "base")
        if head is not None:
            self.write(head)
        return self.check()

    def check(self):
        return subprocess.run([sys.executable, str(self.repo / "scripts" / "check-feature-gaps.py"), "--base", "HEAD"],
                              capture_output=True, text=True)

    def test_a_new_gap_fails_and_is_named(self):
        r = self.run_check(features(feature("'Stats'")), features(feature("'Stats'", simple=GAP)))
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("'Stats' does not work in Simple, and it is a new gap", r.stdout)
        self.assertEqual(r.stdout.count("new gap"), 1, r.stdout)

    def test_a_new_feature_with_one_look_fails(self):
        r = self.run_check(features(feature("'Stats'")), features(feature("'Stats'"), feature("'Dome'", full=GAP)))
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("'Dome' does not work in Full", r.stdout)

    def test_a_gap_on_the_phone_only_counts(self):
        r = self.run_check(features(feature("'Stats'")), features(feature("'Stats'", phone=GAP)))
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("'Stats' does not work in Simple on a phone", r.stdout)

    def test_the_same_gaps_or_fewer_pass(self):
        before = features(feature("'Stats'", simple=GAP), feature("\"Tonight's best\"", full=GAP))
        r = self.run_check(before, None)
        self.assertIn("3 gaps left, 0 closed here", r.stdout)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.write(features(feature("'Stats'", phone=GAP), feature("\"Tonight's best\"", full=GAP)))
        r = self.check()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("2 gaps left, 1 closed here", r.stdout)

    def test_the_first_list_passes(self):
        r = self.run_check(None, features(feature("'Stats'", simple=GAP)))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_a_new_exception_is_pointed_out(self):
        allowed = "Allowed('Too big for Simple.', decidedIn: '#1772')"
        r = self.run_check(features(feature("'Stats'", simple=GAP)), features(feature("'Stats'", simple=allowed)))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("::warning", r.stdout)
        self.assertIn("'Stats' is now excused from Simple (#1772)", r.stdout)

    def test_an_exception_with_no_decision_fails(self):
        allowed = "Allowed('Too big for Simple.', decidedIn: 'me')"
        r = self.run_check(features(feature("'Stats'")), features(feature("'Stats'", simple=allowed)))
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("names no decision", r.stdout)

    def test_a_gap_it_cannot_read_fails(self):
        hidden = "const _later = Gap('Hidden.');\n"
        r = self.run_check(features(feature("'Stats'")), features(feature("'Stats'", simple="_later")) + hidden)
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("write each Gap", r.stdout)

    def test_a_feature_that_just_leaves_the_list_fails(self):
        r = self.run_check(features(feature("'Stats'"), feature("'Dome'", full=GAP)), features(feature("'Stats'")))
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("'Dome' is gone from the list", r.stdout)

    def test_a_removed_feature_with_its_reason_passes_and_closes_nothing(self):
        removed = "const removedFeatures = <String, String>{\n  'Dome': 'Ara drives no dome (#12).',\n};\n"
        r = self.run_check(features(feature("'Stats'"), feature("'Dome'", full=GAP)),
                           removed + features(feature("'Stats'")))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("'Dome' leaves the list of features: Ara drives no dome (#12).", r.stdout)
        self.assertIn("0 gaps left, 0 closed here", r.stdout)

    def test_a_renamed_feature_keeps_its_gap(self):
        renamed = "const renamedFeatures = <String, String>{\n  'Dome': \"The dome's shutter\",\n};\n"
        r = self.run_check(features(feature("'Dome'", full=GAP)),
                           renamed + features(feature("\"The dome's shutter\"", full=GAP)))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("1 gaps left, 0 closed here", r.stdout)
        self.write(renamed + features(feature("\"The dome's shutter\"", simple=GAP, full=GAP)))
        self.assertEqual(self.check().returncode, 1)

    def test_a_rename_onto_a_feature_that_was_there_fails(self):
        renamed = "const renamedFeatures = <String, String>{\n  'Dome': 'Stats',\n};\n"
        r = self.run_check(features(feature("'Stats'", simple=GAP), feature("'Dome'")),
                           renamed + features(feature("'Stats'", simple=GAP)))
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("'Dome' cannot take the name 'Stats'", r.stdout)

    def test_two_features_renamed_to_one_fail(self):
        renamed = "const renamedFeatures = <String, String>{\n  'Dome': 'Roof',\n  'Shed': 'Roof',\n};\n"
        r = self.run_check(features(feature("'Dome'", full=GAP), feature("'Shed'")),
                           renamed + features(feature("'Roof'", full=GAP)))
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)
        self.assertIn("'Shed' cannot take the name 'Roof'", r.stdout)

    def test_a_rename_of_an_earlier_pull_request_still_passes(self):
        renamed = "const renamedFeatures = <String, String>{\n  'Dome': 'Roof',\n};\n"
        r = self.run_check(renamed + features(feature("'Roof'", full=GAP)), None)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)

    def test_an_excused_gap_is_not_closed(self):
        allowed = "Allowed('Too big for Simple.', decidedIn: '#1772')"
        r = self.run_check(features(feature("'Stats'", full=GAP)), features(feature("'Stats'", full=allowed)))
        self.assertIn("0 gaps left, 0 closed here", r.stdout)

    def test_a_gap_closed_by_a_test_is_pointed_out(self):
        r = self.run_check(features(feature("'Stats'", simple=GAP)), features(feature("'Stats'", simple=BY_ITSELF)))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn("2 closed here", r.stdout)
        self.assertEqual(r.stdout.count("::warning"), 1, r.stdout)
        self.assertIn("because of the test 'rain shows'", r.stdout)

    def test_a_page_added_to_an_old_feature_is_pointed_out(self):
        base = features(feature("'Stats'", covers="['StatsTab']"), feature("'Dome'", covers="['DomePanel']"))
        r = self.run_check(base, features(feature("'Stats'", covers="[\n      'StatsTab',\n      'StatsDialog',\n    ]"),
                                          feature("'Dome'"), feature("'Roof'", covers="['DomePanel', 'RoofPanel']")))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(r.stdout.count("::warning"), 1, r.stdout)
        self.assertIn("StatsDialog is new under 'Stats'. Does it open in Simple", r.stdout)

    def test_a_new_holder_of_pages_is_pointed_out(self):
        def holders(*names):
            return "const pageHolders = {\n%s};\n\n" % "".join("  '%s',\n" % name for name in names)
        r = self.run_check(holders("AppShell") + features(feature("'Stats'")),
                           holders("AppShell", "SimpleOnlyPage") + features(feature("'Stats'")))
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(r.stdout.count("::warning"), 1, r.stdout)
        self.assertIn("SimpleOnlyPage is a new name in pageHolders", r.stdout)

    def test_a_missing_list_fails(self):
        self.write(features(feature("'Stats'")))
        self.git("add", ".")
        self.git("commit", "-q", "-m", "base")
        (self.repo / LIST).unlink()
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout + r.stderr)

    def test_the_real_list_is_readable(self):
        r = subprocess.run([sys.executable, str(REPO_ROOT / "scripts" / "check-feature-gaps.py"), "--list"],
                           capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)


if __name__ == "__main__":
    unittest.main()
