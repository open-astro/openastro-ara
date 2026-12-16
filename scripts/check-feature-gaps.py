#!/usr/bin/env python3
"""Keep the list of gaps between the two looks from growing (ADR 0027).

client/openastroara_client/lib/features/feature_list.dart names every feature
of the app with its way into each look: `simple:`, `phone:` (Simple on a
phone, the same as `simple:` when left out) and `full:`. A look that does not
have the feature yet says `Gap('<why>')`. This script compares
the gaps with the base branch's and fails when there is a new one. A gap is
closed only when its feature is still listed and that look has a Way or a
ByItself.

A feature never just leaves the list: the script fails unless the old name is
in `renamedFeatures` (old name: new name) or `removedFeatures` (name: reason),
both in the same file. A new name is new: one feature cannot take over another's
name, nor two take the same one, as the gap of one of them would be lost.

Three things a machine cannot judge are printed as warnings for the reviewer: a
gap that is now ByItself (does that test show the feature?), a page added to a
feature that was there before (does it open in both looks?) and a new name in
`pageHolders`, which belong to no feature (does it only hold the others?).

A look that goes without on purpose says `Allowed('<why>', decidedIn: ...)`.
Only the maintainer allows that, so a new one is printed as a warning, and
`decidedIn` must name an issue, a pull request or a decision record.

Usage:
    check-feature-gaps.py [--base REV]   compare with the base (what CI runs)
    check-feature-gaps.py --list         print the gaps that are left

Without --base, FEATURE_GAPS_BASE is read, then the base is resolved as
check-falsified-by.py does it.
"""

import importlib.util
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LIST = "client/openastroara_client/lib/features/feature_list.dart"
LOOKS = {"simple": "Simple", "phone": "Simple on a phone", "full": "Full"}

NAME_RE = re.compile(r"""\s*(?:'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)")""")
ENTRY_RE = re.compile(r"\b(simple|phone|full):\s*(Way|ByItself|Gap|Allowed)\(")
PROOF_RE = re.compile(r"test:\s*(r?'[^\n]*'|r?\"[^\n]*\")\s*,?\s*\n")
COVERS_RE = re.compile(r"covers:\s*(?:const\s*)?\[([^\]]*)\]")
MAP_RE = r"const %s = (?:<String, String>)?\{(.*?)\};"
STRING = r"""(?:'((?:[^'\\]|\\.)*)'|"((?:[^"\\]|\\.)*)")"""
PAIR_RE = re.compile(STRING + r"\s*:\s*" + STRING)
DECIDED_RE = re.compile(r"decidedIn:\s*'(#\d+|ADR \d{4})'")


class Unreadable(Exception):
    pass


def body_of(text):
    _, start, body = text.partition("const features = ")
    if not start:
        raise Unreadable("there is no `const features = ` in it")
    return re.sub(r"^\s*//.*$", "", body, flags=re.M)


def read_covers(text):
    """Return {feature: the pages it covers}."""
    covers = {}
    for part in re.split(r"\bFeature\(", body_of(text))[1:]:
        name = NAME_RE.match(part)
        found = COVERS_RE.search(part)
        covers[name[1] or name[2]] = {a or b for a, b in re.findall(STRING, found[1])} if found else set()
    return covers


def read_holders(text):
    """The names in `const pageHolders = {...};`, of no feature."""
    plain = re.sub(r"^\s*//.*$", "", text, flags=re.M)
    found = re.search(r"const pageHolders = (?:<String>)?\{(.*?)\};", plain, flags=re.S)
    return {a or b for a, b in re.findall(STRING, found[1])} if found else set()


def read_map(text, name):
    """`const <name> = {'a': 'b'};` as a dict; a list without it has none."""
    found = re.search(MAP_RE % name, re.sub(r"^\s*//.*$", "", text, flags=re.M), flags=re.S)
    return {a or b: c or d for a, b, c, d in PAIR_RE.findall(found[1])} if found else {}


def read_list(text):
    """Return {(feature, look): (kind, detail)}; detail is an Allowed's decision or a ByItself's test."""
    body = body_of(text)
    written = len(re.findall(r"\bGap\(", body))
    read = len([m for m in ENTRY_RE.finditer(body) if m[2] == "Gap"])
    if written != read:
        raise Unreadable("write each Gap in place, after `simple:`, `phone:` or `full:`")
    entries = {}
    for part in re.split(r"\bFeature\(", body)[1:]:
        name = NAME_RE.match(part)
        if not name:
            raise Unreadable("a Feature does not start with its name")
        feature = name[1] or name[2]
        found = {}
        for m in ENTRY_RE.finditer(part):
            rest = part[m.end():]
            detail = None
            if m[2] == "Allowed":
                decided = DECIDED_RE.search(rest)
                detail = decided and decided[1]
            elif m[2] == "ByItself":
                proof = PROOF_RE.search(rest)
                detail = proof and proof[1]
            found[m[1]] = (m[2], detail)
        found.setdefault("phone", found.get("simple"))
        for look in LOOKS:
            if not found.get(look):
                raise Unreadable("%s has no readable `%s:`; write it as Way(, ByItself(, Gap( or Allowed("
                                 % (feature, look))
            entries[feature, look] = found[look]
    return entries


def text_at(rev):
    """The list at `rev`, or None when that commit has none."""
    r = subprocess.run(["git", "-C", str(ROOT), "show", "%s:%s" % (rev, LIST)], capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else None


def resolve_base(explicit):
    spec = importlib.util.spec_from_file_location("check_falsified_by", ROOT / "scripts" / "check-falsified-by.py")
    falsified = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(falsified)
    return falsified.resolve_base(explicit)


def gaps(entries):
    return {key for key, (kind, _) in entries.items() if kind == "Gap"}


def warn(text):
    print("::warning title=Both looks::" + text)


def main(argv):
    path = ROOT / LIST
    if not path.is_file():
        print("feature-gaps: %s is gone. It is the list of every feature and its way into both looks." % LIST)
        return 1
    text = path.read_text(encoding="utf-8")
    try:
        head = read_list(text)
    except Unreadable as e:
        print("feature-gaps: cannot read %s: %s." % (LIST, e))
        return 1

    if argv == ["--list"]:
        left = gaps(head)
        for feature, look in head:
            if (feature, look) in left and not (look == "phone" and (feature, "simple") in left):
                print("%s: %s" % (LOOKS[look], feature))
        return 0
    if argv and (len(argv) != 2 or argv[0] != "--base"):
        print("usage: check-feature-gaps.py [--list | --base REV]", file=sys.stderr)
        return 2

    errors = ["'%s' is excused from %s but names no decision. Set decidedIn to the maintainer's issue ('#1234') "
              "or record ('ADR 0027')." % (feature, LOOKS[look])
              for (feature, look), (kind, decided) in head.items() if kind == "Allowed" and not decided]
    before_text = text_at(resolve_base(argv[1] if argv else os.environ.get("FEATURE_GAPS_BASE")))
    if before_text is None:
        before_text = text
    renamed, removed = read_map(text, "renamedFeatures"), read_map(text, "removedFeatures")
    names = {feature for feature, _ in head}

    def now(feature):
        return feature if feature in names else renamed.get(feature, feature)

    base = read_list(before_text)
    base_names = {feature for feature, _ in base}
    taken = set(base_names)
    for feature in sorted(base_names - names):
        name = now(feature)
        if name != feature and name in taken:
            errors.append("'%s' cannot take the name '%s': another feature has it, and the gap of one of the two would "
                          "be lost. Give it a new name; or, if it is part of that one now, say so in removedFeatures."
                          % (feature, name))
        taken.add(name)
    before = {(now(feature), look): entry for (feature, look), entry in base.items()}
    for feature in sorted({feature for feature, _ in before} - names):
        if feature in removed:
            warn("'%s' leaves the list of features: %s" % (feature, removed[feature]))
        else:
            errors.append("'%s' is gone from the list. Put it back; or, if it has another name now or the app no "
                          "longer has it, say so in renamedFeatures or removedFeatures." % feature)
    new = gaps(head) - gaps(before)
    for feature, look in sorted(new):
        if look == "phone" and (feature, "simple") in new:
            continue  # one line per feature: the phone follows Simple
        errors.append("'%s' does not work in %s, and it is a new gap. Make it work there in this pull request."
                      % (feature, LOOKS[look]))
    closed = 0
    for (feature, look), (kind, detail) in head.items():
        was = before.get((feature, look), ("",))[0]
        if kind == "Allowed" and detail and was != "Allowed":
            warn("'%s' is now excused from %s (%s). Only the maintainer can allow this."
                 % (feature, LOOKS[look], detail))
        if was == "Gap" and kind in ("Way", "ByItself"):
            closed += 1
            if kind == "ByItself" and not (look == "phone" and head[feature, "simple"] == (kind, detail)):
                warn("'%s' is no gap in %s any more because of the test %s. Does that test show the feature there?"
                     % (feature, LOOKS[look], detail))
    covered_before = read_covers(before_text)
    known = set().union(*covered_before.values())
    old_names = {now(feature) for feature in covered_before}
    for feature, pages in read_covers(text).items():
        for page in sorted(pages - known) if feature in old_names else ():
            warn("%s is new under '%s'. Does it open in Simple, in Simple on a phone and in Full?" % (page, feature))
    for holder in sorted(read_holders(text) - read_holders(before_text)):
        warn("%s is a new name in pageHolders, so it belongs to no feature. Does it only hold the pages of others?"
             % holder)
    for e in errors:
        print("feature-gaps: " + e)
    if errors:
        print("Ara is one app with two looks: a feature works in Simple, in Simple on a phone and in Full "
              "(docs/adr/0027).")
        return 1
    print("No new gap between the looks: %d gaps left, %d closed here." % (len(gaps(head)), closed))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
