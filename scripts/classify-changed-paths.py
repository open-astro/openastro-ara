#!/usr/bin/env python3
"""Classify a PR's changed paths into the CI buckets that must run.

Reads newline-separated paths on stdin, writes `key=value` lines on stdout in
`$GITHUB_OUTPUT` form. Called by the `changes` job in .github/workflows/ci.yml;
see #1020 for why this is a job-level gate rather than a workflow `paths:`
filter.

Three outputs:

  docs_only  the pre-existing gate (#1020). Unchanged semantics, deliberately:
             it gates REQUIRED contexts, where a wrong skip is counted by
             GitHub as a pass and merges a broken PR with nothing red.
  dotnet     the .NET build/test graph -- gates `analyzer-gate` and the two
             Alpaca jobs, none of which are required contexts.
  client     the Flutter client -- gates `client-build`, not a required
             context either.

The direction of failure is the whole design. A bucket is dropped only when
*every* changed path is provably irrelevant to it, and an unrecognised path is
never assumed irrelevant. Adding an entry below is a deliberate act with a
test; forgetting to costs a full matrix run, not a silent skip.

The two buckets are not symmetrical, on purpose:

  dotnet  OPEN. An unknown path sets it. The .NET graph spans a dozen
          top-level project directories, the solution, Directory.Build.props,
          vendored C sources and the packaging tree, and a new one must not
          have to be registered here before CI notices it.
  client  CLOSED over DIRECTORIES. Every step of `client-test-desktop-shard`
          and `client-build` runs with `working-directory:
          client/openastroara_client`, and the single file they read outside
          it -- `.flutter-version` -- is under `client/` too. So a change in
          any other top-level directory cannot affect a Flutter analyze,
          test or build. Root-level FILES are not covered by that argument:
          `.gitattributes` can rewrite the bytes of `client/**` at checkout,
          so an unrecognised root file sets both buckets.
          `.github/workflows/ci.yml`, SHARED_FIXTURES and what the Linux
          smoke of `client-build` reads (its scripts, scripts/version.py,
          docs/RUNNING.md and packaging/client/, #1202, #1203) are the
          directory-path exceptions.
"""

from __future__ import annotations

import sys

# Every bucket this script can emit, besides the separate `docs_only` gate.
BUCKETS = ("dotnet", "client")
ALL = frozenset(BUCKETS)
NONE: frozenset = frozenset()

# Directory prefixes that contain no build input of any kind.
#
# "No build input" is enforced, not assumed: test_classify_changed_paths.py
# walks every tracked file under these prefixes and fails the Sanity job the
# moment one is not prose or an image (#1024). Add the extension there, with
# a reason, before adding a new kind of file here.
#
# `.claude/` is here on purpose (#1024 item 4, PORT_DECISIONS 2026-09-20):
# it holds the merge gate's own rulebook, and the only CI that reads it is
# the Sanity job's script tests (test_port_driver_guards.py and this file's
# tests pin the recipes), which run on every PR regardless of this list;
# `claude-review.yml` runs unconditionally, and §19.1's gate on a rulebook
# change is the review, not the build matrix. Skipping the two job-gated
# required contexts (server-build, registry-gate), the Linux client test
# shards and the macOS and Windows client test shards on a
# SKILL.md-only PR loses nothing that CI ever checked.
#
# codeql.yml's `paths-ignore:` mirrors this tuple; the same test pins it.
INERT_DIRS = (
    "design/",
    "docs/",
    ".claude/",
    ".github/ISSUE_TEMPLATE/",
    # #1812: changelog fragments, read only by scripts/changelog-fragments.py in the Sanity job.
    "changelog.d/",
)

# Files under an INERT_DIRS prefix that a job reads: they run that job's bucket
# and are not docs_only. SequenceV2FieldTableTest compares the checked-in
# v2 schema with the one the daemon generates from its tables, and the v2
# tests read the kind and field rows of the spec through SequenceV2Spec (#2025).
INERT_DIR_BUILD_INPUTS = {
    "docs/specs/sequence-v2.md": frozenset({"dotnet"}),
    "docs/specs/sequence-v2.schema.json": frozenset({"dotnet"}),
    # The Linux smoke in client-build installs the packages its table names
    # (#1202). Without this a wrong name would first fail somebody else's PR.
    "docs/RUNNING.md": frozenset({"client"}),
}

# What the client uploads for its NINA sample files. The client's
# nina_import_upload_test.dart and the daemon's NinaImportUploadTest are both
# held to these files, so a change to one runs both sides.
SHARED_FIXTURES = "OpenAstroAra.Test/fixtures/nina-import/"

# The Linux app's packages, which client-build makes and installs (#1203). The rest of
# packaging/ is the server's.
CLIENT_PACKAGING = "packaging/client/"

# Root-level files that are prose and nothing else. Deliberately short:
# every other root file falls through to the open `dotnet` default. In
# particular `.editorconfig` is NOT here -- it carries the
# `dotnet_diagnostic.*.severity` lines that decide whether the analyzer
# gate's `dotnet build -c Release` passes at all, and `.gitattributes`
# changes the bytes a checkout writes. Neither claim of inertness is
# checkable, so neither is made.
INERT_ROOT_FILES = frozenset(
    {
        "AUTHORS",
        "CONTRIBUTING.md",
        "CHANGELOG.md",
        "COPYING",
        "LICENSE.txt",
        "NOTICE.md",
        "README.md",
    }
)

# Root-level files that ARE build inputs for the .NET graph. Documentation
# only: an unlisted root file reaches the same answer via the open default,
# and the tests assert both routes agree.
DOTNET_ROOT_FILES = frozenset(
    {
        ".editorconfig",  # dotnet_diagnostic.* severities feed the analyzer
        "CommonAssemblyInfo.cs",
        "Directory.Build.props",
        # #2093: the version attributes for the NINA library projects.
        "Directory.Build.targets",
        # #2093: Directory.Build.props reads the release version from it.
        "VERSION",
        "Dockerfile",
        "OpenAstroAra.sln",
        "OpenAstroAra.sln.licenseheader",
        "global.json",
        # §15/§17.2: server-build regenerates and diffs this file. That job
        # is gated on docs_only, so this entry does not change what runs; it
        # is here so the classification is stated rather than reached by
        # the root-file fallthrough.
        "3rd-party-licenses.txt",
    }
)

# scripts/ is mixed: some of it feeds the .NET jobs, some is standalone
# tooling the Sanity job already covers. Anything here that is NOT listed
# falls through to ALL.
SCRIPT_RULES = {
    "scripts/build-astrometry-natives.sh": frozenset({"dotnet"}),
    "scripts/get-alpaca-simulators.sh": frozenset({"dotnet"}),
    # Produces 3rd-party-licenses.txt, which server-build diffs; server-build
    # runs on docs_only regardless, so this is stated, not load-bearing.
    "scripts/generate-3rd-party-licenses.py": frozenset({"dotnet"}),
    # The Linux smoke in client-build (#1202).
    "scripts/linux-smoke.sh": frozenset({"client"}),
    "scripts/linux-smoke-all.sh": frozenset({"client"}),
    "scripts/linux-smoke-container.sh": frozenset({"client"}),
    "scripts/linux-smoke-gbm.c": frozenset({"client"}),
    "scripts/linux-smoke-close.py": frozenset({"client"}),
    "scripts/linux-smoke-exit.c": frozenset({"client"}),
    "scripts/linux-runtime-packages.py": frozenset({"client"}),
    "scripts/check-linux-smoke.py": frozenset({"client"}),
    # packaging/client/build.sh in client-build asks it for the version of the packages
    # (#1203). It also names server-build's .deb, as nightly-version.py below does.
    "scripts/version.py": frozenset({"client"}),
    # Standalone tooling, unit-tested by the Sanity job, read by nothing else.
    "scripts/check-flutter-release.py": NONE,
    # PR-body and decision-record gates: run by pr-body.yml, decision-records.yml,
    # claude-review.yml and the Sanity job, read by no .NET or client job.
    "scripts/adr_grammar.py": NONE,
    "scripts/check-adr-authorization.py": NONE,
    "scripts/check-adr-scope.py": NONE,
    "scripts/check-adr-shape.py": NONE,
    "scripts/check-falsified-by.py": NONE,
    "scripts/check-feature-gaps.py": NONE,
    "scripts/check-pr-template.py": NONE,
    "scripts/check-settings-registry.mjs": NONE,
    "scripts/check-help-registry.mjs": NONE,
    "scripts/fit-star-count-model.py": NONE,
    # Changelog fragment check (#1812): run by the Sanity job, read by no .NET or client job.
    "scripts/changelog-fragments.py": NONE,
    # Run by merge-queue.yml on a merge group only.
    "scripts/merge-gate.sh": NONE,
    # Run by auto-queue.yml after a review run only.
    "scripts/auto-queue.sh": NONE,
    # Release tooling (#2093, docs/RELEASES.md): run by release.yml,
    # issue-labels.yml, close-linked-issues.yml, pr-body.yml (merge-down.py via
    # check-falsified-by.py) and the Sanity job's tests. nightly-version.py
    # (which reads changelog-fragments.py) also names server-build's .deb;
    # server-build is gated on docs_only, not dotnet, so it runs for it
    # regardless. No job gated on dotnet or client reads them.
    "scripts/release-tag.py": NONE,
    "scripts/release-tag-cases.txt": NONE,
    "scripts/changelog-section.py": NONE,
    "scripts/nightly-version.py": NONE,
    "scripts/merge-down.py": NONE,
    "scripts/close-linked-issues.py": NONE,
    "scripts/check-issue-labels.py": NONE,
    # Run by stale.yml once a day, and by the Sanity job's tests.
    "scripts/stale-issues.py": NONE,
    "scripts/source-archive.sh": NONE,
}

# .github/ is mixed the same way. An explicit list, not a suffix rule: a
# `.github/actions/*/action.yml` composite consumed by analyzer-gate would
# be a .yml that very much affects the .NET graph, so anything under
# .github/ that is not named here (or under ISSUE_TEMPLATE/) falls through
# to the open `dotnet` default.
GITHUB_RULES = {
    # CI itself changed: validate the whole matrix, whatever else is in the PR.
    ".github/workflows/ci.yml": ALL,
    # Sibling workflows: none of them builds or tests anything ci.yml gates.
    ".github/workflows/check-flutter.yml": NONE,
    ".github/workflows/claude-review.yml": NONE,
    ".github/workflows/codeql.yml": NONE,
    ".github/workflows/decision-records.yml": NONE,
    ".github/workflows/pr-body.yml": NONE,
    ".github/workflows/label-trusted-authors.yml": NONE,
    ".github/workflows/merge-queue.yml": NONE,
    ".github/workflows/auto-queue.yml": NONE,
    # #2093 release workflows: tag pushes, issue events and merged stable PRs only.
    ".github/workflows/release.yml": NONE,
    ".github/workflows/issue-labels.yml": NONE,
    ".github/workflows/stale.yml": NONE,
    ".github/workflows/close-linked-issues.yml": NONE,
    ".github/dependabot.yml": NONE,
    ".github/FUNDING.yml": NONE,
    ".github/pull_request_template.md": NONE,
    # Run by the Unicode scan step of the (ungated) Sanity job only.
    ".github/scripts/check-unicode.py": NONE,
}


def buckets_for(path: str) -> frozenset:
    """The buckets `path` can affect. Unrecognised paths affect everything."""
    if not path:
        return NONE

    if path in GITHUB_RULES:
        return GITHUB_RULES[path]
    if path in SCRIPT_RULES:
        return SCRIPT_RULES[path]

    if path in INERT_DIR_BUILD_INPUTS:
        return INERT_DIR_BUILD_INPUTS[path]
    if path.startswith(SHARED_FIXTURES):
        return ALL
    if path.startswith(CLIENT_PACKAGING):
        return frozenset({"client"})

    for prefix in INERT_DIRS:
        if path.startswith(prefix):
            return NONE

    # Python tooling for the repo's own scripts, run by the Sanity job.
    if path.startswith("scripts/tests/"):
        return NONE

    if path.startswith("client/"):
        # pubspec.lock is read by scripts/generate-3rd-party-licenses.py,
        # whose output server-build diffs -- but server-build is gated on
        # docs_only, not dotnet, so it runs for this path regardless. No job
        # gated on `dotnet` reads anything under client/, so a lockfile bump
        # (every Dependabot pub PR) must not pay for the analyzer and the two
        # Alpaca jobs. If server-build is ever moved onto `dotnet`, this is
        # the carve-out to bring back; test_the_client_lockfile_stays_client_only
        # says so.
        return frozenset({"client"})

    if "/" not in path:
        if path in INERT_ROOT_FILES:
            return NONE
        # A root-level *.md that is not listed is still prose.
        if path.endswith(".md"):
            return NONE
        if path in DOTNET_ROOT_FILES:
            return frozenset({"dotnet"})
        # An unrecognised root file. Not `{"dotnet"}`: a `.gitattributes`
        # line like `client/** text eol=lf` changes what checkout writes
        # under client/, so the closed-over-directories argument does not
        # apply here. Both buckets, and the path is named on stderr.
        print(f"unclassified root file, running everything: {path}", file=sys.stderr)
        return ALL

    # Unknown, and in a top-level directory other than client/ -- so it cannot
    # reach the Flutter jobs (see the module docstring), but it may well reach
    # the .NET graph.
    print(f"unclassified path, running the .NET jobs: {path}", file=sys.stderr)
    return frozenset({"dotnet"})


def is_docs_path(path: str) -> bool:
    """The ORIGINAL #1020 docs_only rule, preserved exactly.

    Not re-expressed in terms of `buckets_for`: this one gates required
    contexts, and the two must be able to disagree without one quietly
    widening the other. Notably a nested `*.md` is NOT docs here --
    OpenAstroAra.Test/fixtures/SIMULATORS_VERSION.md exists to be verified by
    analyzer-gate and re-downloaded by the Alpaca jobs, and the §14.5.1
    auto-bump PR touches that file and nothing else.
    """
    if path in INERT_DIR_BUILD_INPUTS:
        return False
    for prefix in INERT_DIRS:
        if path.startswith(prefix):
            return True
    if "/" in path:
        return False
    return path.endswith(".md") or path in ("LICENSE.txt", "COPYING")


def classify(paths) -> dict:
    """Map changed paths to CI outputs. An empty diff runs everything."""
    paths = [p.strip() for p in paths if p.strip()]
    if not paths:
        return {"docs_only": False, "dotnet": True, "client": True}

    affected: set = set()
    for path in paths:
        affected |= buckets_for(path)

    return {
        "docs_only": all(is_docs_path(p) for p in paths),
        "dotnet": "dotnet" in affected,
        "client": "client" in affected,
    }


def main() -> int:
    result = classify(sys.stdin.read().splitlines())
    for key, value in result.items():
        print(f"{key}={'true' if value else 'false'}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:  # noqa: BLE001 - fail safe, never fail closed
        # Match the workflow's own trap: a classifier that cannot decide must
        # run everything rather than skip something it failed to reason about.
        print(f"classifier failed ({exc}) -> running everything", file=sys.stderr)
        print("docs_only=false")
        print("dotnet=true")
        print("client=true")
        sys.exit(0)
