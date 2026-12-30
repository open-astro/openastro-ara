"""The Guider version that the openastroara-server package asks for (docs/RELEASES.md, "The Guider of a release")."""

import re
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
CONTROL = REPO_ROOT / "packaging" / "debian" / "DEBIAN" / "control.template"


class PackageGuiderVersionTest(unittest.TestCase):
    def test_the_package_wants_a_tested_guider_and_does_not_need_one(self):
        fields = dict(re.findall(r"(?m)^([A-Za-z-]+): (.*)$", CONTROL.read_text()))
        self.assertRegex(fields["Recommends"], r"\bopenastro-guider \(>= \d+\.\d+\.\d+~\)")
        # Ara runs on a rig that has no Guider (docs/adr/0020), and apt must never remove one for Ara.
        for field in ("Depends", "Breaks", "Conflicts"):
            self.assertNotIn("guider", fields.get(field, ""))


if __name__ == "__main__":
    unittest.main()
