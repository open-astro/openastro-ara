# AGENTS.md

## Agent skills

### Issue tracker

Issues live in GitHub Issues on `open-astro/openastro-ara` (use `gh -R open-astro/openastro-ara`). See `docs/agents/issue-tracker.md`.

### Triage labels

Default vocabulary: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: `GLOSSARY.md` and `docs/adr/` at the repo root, created lazily. See `docs/agents/domain.md`.

## Flutter client state

Client state is hand-written Riverpod 3 providers (`Notifier`, `AsyncNotifier`) in `client/openastroara_client/lib/state/`; the client has no code generation.

- `ref.watch` in `build`, `ref.read` in callbacks, `ref.listen` for side effects.
- A widget whose content is an `AsyncValue` renders data, loading and error (`.when`, or a `switch` on `AsyncData` / `AsyncLoading` / `AsyncError`). Code that needs only the current value reads it as nullable.

## Both looks

Ara is one app with two looks, Simple Mode and Standard Mode (`docs/adr/0027-one-app-two-looks.md`). A pull request that adds or changes a user-facing feature makes it work in Simple Mode, in Simple Mode on a phone and in Standard Mode.

- Keep the feature's line in `client/openastroara_client/lib/features/feature_list.dart` right, and remove a `Gap` when you close it. Never add a `Gap`; only the maintainer allows an `Allowed`.
- In Simple Mode a rare expert feature is a link to the page Standard Mode uses, not a new panel.
- Check: `flutter test test/both_looks` and `python3 scripts/check-feature-gaps.py`.

## Changelog

A user-visible change adds `changelog.d/<branch-slug>.md`; never edit `CHANGELOG.md` (only the release step writes it). Format and commands: `changelog.d/README.md`; CI runs `scripts/changelog-fragments.py --check`.

## Releases

The process is `docs/RELEASES.md`; `/bump-release` drives it. A release is a tag, notes, the source tarball and the ready-made Linux and Windows apps on GitHub. The `openastroara-server` `.deb` goes out only on `apt.openastro.net`, which builds it from the tag; never attach one to a GitHub Release or keep one as an artifact. Everything is free for everyone. macOS, Android and iOS have no ready-made app yet.

- Never edit `VERSION`, the README badge line, the `pubspec.yaml` version or the client's `kAraAppVersion` in a feature PR. Only a release PR or a merge down changes them.
- A PR targets `stable/X.Y` only when it fixes a defect introduced after the previous stable release; everything else targets `master`. Fixes reach `master` by a merge-down PR (merge commit, never squash), never by cherry-pick.

## Pull request body

The PR body follows `.github/pull_request_template.md`. The `PR body` workflow checks it when a PR is opened, edited or pushed (four jobs, optional until branch protection requires them):

- `pr-template` (`scripts/check-pr-template.py`): every `##` heading of the template is in the body, and each section holds own content, not the template's placeholder text. A heading of the form "A or B" accepts either path alone. Dependabot PRs skip it.
- `falsified-by` (`scripts/check-falsified-by.py`): every test case the PR adds or renames is listed under `Falsified by:` with the one production-code change that makes it fail. A case is a Dart `test(` or `testWidgets(` name, a C# NUnit or xUnit method (`Class.Method`) or a Python tooling test (`Class.method`). Grammar: `- "<case name>": <path>:<line> <change of 3 words or more>`. The path must exist and be production code (the client library, `client/openastroara_client/linux/runner/`, a daemon project that is not a test project, `scripts/` outside `scripts/tests/`, `.github/workflows/`, `packaging/`); a helper path (test tree, harness) is accepted only when the case name says a `Fake*`, `Mock*` or `TestHarness` is the subject. A moved case is not new; a line that names no case at HEAD is stale. Put the list in the Verification section.
- `decision-records` (`scripts/check-adr-scope.py`): the `## Decision records` section names, by four-digit number, every record the PR adds, edits, renames or deletes, or says `None`. Naming a `proposed` record makes the PR its pilot change: that record's rules join the review checklist, and they do not on any other PR.
- `both-looks` (`scripts/check-feature-gaps.py`): the gaps in the client's feature list do not grow. It reads the code; the body says the way into each look under `## Both looks`.

The PR body reaches these scripts only through the environment (`PR_BODY`), never a command line. The decision-record grammar (Status line, sections, numbered rules with `Scope:` and `Checked by:`) is in `docs/adr/README.md` and `scripts/adr_grammar.py`; `scripts/check-adr-shape.py` enforces it in the Sanity job. A PR that changes a record needs a collaborator's `ADR authorized <sha>` comment (`adr-authorization` status).
