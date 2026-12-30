# Releases, betas and stable branches

This page says how OpenAstro Ara is versioned and released. The scheme is
AlpacaBridge's (its `docs/beta-channel.md`). A release is a git tag,
plain-language notes and the full source on GitHub, and a ready-made package of
Ara Server for the rig on <https://apt.openastro.net>. Everything is free for
everyone. The Linux and Windows apps are ready-made too ([INSTALL_APP.md](INSTALL_APP.md)).
For other systems you build the app yourself (see [RUNNING.md](RUNNING.md)).

Development stays on `master`. Each minor or major release is cut onto a stable
branch `stable/X.Y`, tested as a beta, hardened with bug fixes only, and then
promoted to a stable release. Day-to-day PR work on `master` does not change.

## Version spellings

One root file, `VERSION`, holds the version. It is one line: `X.Y.Z` for a stable
release or `X.Y.Z~betaN` (N is 1 or more) for a beta. `master` holds the last
stable version (now `0.0.1`, before the first release). A beta `VERSION` only
ever lives on a `stable/X.Y` branch.

Git refs cannot hold `~`, and Debian needs `~` so a beta sorts below its final
version. So the version has four spellings. `scripts/version.py` and
`scripts/release-tag.py` map one to the other.

| Stage       | `VERSION` file | Git tag         | Shown in the app and API | Client `pubspec.yaml`     | `.deb` version (tagged build) |
| ----------- | -------------- | --------------- | ------------------------ | ------------------------- | ------------------ |
| First beta  | `1.0.0~beta1`  | `v1.0.0-beta.1` | `1.0.0-beta.1`           | `1.0.0-beta.1+<build>`    | `1.0.0~beta1`      |
| Second beta | `1.0.0~beta2`  | `v1.0.0-beta.2` | `1.0.0-beta.2`           | `1.0.0-beta.2+<build>`    | `1.0.0~beta2`      |
| Stable      | `1.0.0`        | `v1.0.0`        | `1.0.0`                  | `1.0.0+<build>`           | `1.0.0`            |
| Hotfix      | `1.0.1`        | `v1.0.1`        | `1.0.1`                  | `1.0.1+<build>`           | `1.0.1`            |
| Next beta   | `1.1.0~beta1`  | `v1.1.0-beta.1` | `1.1.0-beta.1`           | `1.1.0-beta.1+<build>`    | `1.1.0~beta1`      |

The app, `/server/info` (`version`), `/server/versions` (`daemonVersion`) and the
mDNS record all show the middle spelling (SemVer). The `~` form appears only in
`VERSION` and in `.deb` version strings.

The README carries a badge line with the same version, in this exact form:

```markdown
#### [1.0.0-beta.1] - 2026-12-01 · [Changelog](CHANGELOG.md)
```

The app takes its own version from a constant, `kAraAppVersion` in
`client/openastroara_client/lib/version/ara_version.dart`, in the display
spelling. It does not read the platform's version, because Apple platforms can
drop the `-beta.N` and make a beta look stable. Only the build number (after
the `+`) comes from the platform.

`python3 scripts/version.py --check` fails unless `VERSION`, the `pubspec.yaml`
version (before the `+`), `kAraAppVersion` and the badge agree.

**Never edit `VERSION`, the badge, the `pubspec.yaml` version or
`kAraAppVersion` in a feature PR.**
Only a release PR (`/bump-release`) or a merge down changes them.

## Branch model

- `master`: all development. PRs go here as usual and land through the merge
  queue, which squashes.
- `stable/X.Y`: long-lived. It is cut from `master` at the first beta of `X.Y`,
  when `master` holds what the release should contain. The name is
  `stable/X.Y`, not `release/...`, because `/bump-release` uses
  `release/X.Y.Z` for its short-lived release PR branch.
- At most two stable branches exist at once: the current stable and, during a
  beta, the next one.

## Rules for the stable branch

- Bug and stability fixes only: crashes, hangs, races, wrong device behaviour,
  build and install failures, and docs fixes for the release itself. No
  features, no refactors, no new device support. Every fix also passes the
  admission test below.
- **Admission test.** A PR targets `stable/X.Y` only when it fixes a defect or
  regression introduced after the previous stable release (the last stable tag
  before `X.Y.0`), so that release did not have the defect. Everything else
  targets `master`: a defect the previous stable release also had, and every
  feature, refactor, test, tooling or docs change. "Fixes a real bug" is not
  enough: a long-standing defect is a `master` fix that ships in the next minor.
  Build, install and release-docs fixes qualify only when the problem is new
  since the previous stable release.
- **0.9 is the first release line and has no previous stable release**, so on
  `stable/0.9` every defect fix passes the admission test. Features, refactors
  and new device support still go to `master`. The first release is
  `0.9.0-beta.1`. 1.0 comes later, when the update system works and a maintainer
  names it. Its first beta then cuts a new `stable/1.0` from `master`, as for
  every line. An old branch of that name, cut on 2026-11-20, never had a release
  and was removed: do not restore it.
- Some fixes go to `master` even when they pass the test, because they undo the
  hardware testing the beta exists to gather: a rewrite of an exposure, slew,
  guiding or sequencer state machine, a new device seam or fake, or a change to
  what the daemon tells a client a device can do. A maintainer may still admit
  such a fix by naming it in an issue on the release's open milestone. That is
  a maintainer decision, never a rule a contributor meets by filing an issue, and
  it never admits a defect the previous stable release also had.
- A PR that misses the bar is retargeted with `gh pr edit --base master` before
  review, not reviewed on the stable branch.
- Fixes land on the stable branch and reach `master` through a merge down.
  **No cherry-picks.**
- A fix PR into `stable/X.Y` runs the same CI and review bot, and adds its
  `changelog.d/` fragment as usual. The fragment reaches `master` in the merge
  down and is used at promotion.
- GitHub closes `Closes #N` issues only for a PR merged into the default branch.
  A PR merged into `stable/**` closes the issues it names with `Closes`, `Fixes`
  or `Resolves` through `.github/workflows/close-linked-issues.yml`
  (`scripts/close-linked-issues.py`). `Refs #N`, other repositories and PR
  numbers are ignored.
- **Bootstrap of a new stable branch.** `close-linked-issues.yml` runs the
  script from the merged commit on the stable branch, so it works from the first
  fix. `issue-labels.yml` runs on issue events, which use the default branch's
  workflows, so it does nothing until the first merge down brings it to
  `master`.
- CI also runs on pushes to `stable/**`. The repository ruleset "stable branch
  protection" on `refs/heads/stable/**` allows pull requests only, blocks
  deletion and force-push, allows only the merge-commit method, and needs the
  same checks as `master`. It lives in GitHub
  settings, not in this repository.
- Each stable branch has its own merge queue, which merges with a merge
  commit. GitHub does not allow a merge queue on a wildcard, so cutting
  `stable/X.Y` also adds a ruleset "stable/X.Y merge queue" on that exact
  branch (merge method MERGE). The "stable branch protection" checks do not
  require a PR to be up to date; the queue tests each PR on top of the ones
  ahead of it. When the review bot approves a PR into `stable/X.Y`,
  `scripts/auto-queue.sh` turns on auto-merge, which puts it in that queue.
- Keep a fix branch for `stable/X.Y` up to date by merging `origin/stable/X.Y`
  into it, never `origin/master`: `master` holds work that must not reach the
  stable branch.

## Merge down

A merge down brings a stable branch's fixes into `master` (or into a newer
stable branch). It follows every beta tag, the stable tag and every hotfix.

- **Head branch.** A short-lived branch cut from `stable/X.Y`, named for the
  receiving branch: `merge-down/X.Y-to-master`, or `merge-down/X.Y-to-X.Z` for
  a newer stable branch. Never use `stable/X.Y` itself as the head: GitHub
  deletes a merged PR's head branch, and updating a PR head merges the base into
  it, which would put `master`'s unreleased work on the stable branch.
- **Merge commit, by a maintainer, outside the queue.** `master`'s merge queue
  squashes, and a squash hides the branch history and makes the next merge down
  conflict again. So a maintainer merges a merge-down PR with the merge-commit
  method and an admin bypass (`gh pr merge <N> --merge --admin`). Never squash
  it, and never cherry-pick instead.
  `scripts/auto-queue.sh` never puts a `merge-down/*` PR in the queue.
- **Version files.** The receiving branch keeps its own `VERSION`, README badge,
  `pubspec.yaml` version and `kAraAppVersion`. So `master` never carries a beta version, and a
  dev build of `master` never reports the same version as a published beta.
  The one exception: a merge into `master` that brings a stable release newer
  than `master`'s `VERSION` (the promotion, or a hotfix before the next
  promotion). That release is now the newest, so its `VERSION`, badge,
  `pubspec.yaml` version and `kAraAppVersion` come across.
- `docs/releases/` notes and code come across as they are. A dated
  `## [X.Y.Z]` section of `CHANGELOG.md` goes in version order below the
  receiving branch's sections.
- **Falsified-by.** The PR's commits were already reviewed on the stable
  branch, so the `falsified-by` gate exempts a merge down
  (`scripts/merge-down.py`): only when the head name matches, every commit other
  than merge commits is already on `stable/X.Y`, and no merge commit adds test
  changes. A new commit on the head puts the PR back under the gate.

`/bump-release` has the exact commands.

## Lifecycle of one release

1. **Cut.** Branch `stable/X.Y` from `master`. A release PR on that branch sets
   `VERSION` to `X.Y.0~beta1`, the README badge, `pubspec.yaml` and
   `kAraAppVersion` to `X.Y.0-beta.1`, and adds `docs/releases/X.Y.0-beta.1.md`, started from
   `python3 scripts/changelog-fragments.py --preview --version X.Y.0~beta1`.
   The `changelog.d/` fragments are not used up.
2. **Beta.** A maintainer tags the release PR's merge commit on `stable/X.Y`
   with an annotated tag `vX.Y.0-beta.N` and pushes it. `release.yml` checks the
   tag sits on its own `stable/X.Y` and matches `VERSION`, builds the server
   package and tries it, then makes a GitHub pre-release from the notes file with
   the source tarball attached. The apt repository then builds and publishes the
   package. Then merge down into `master`. If the publish job fails, re-run it the
   same day: the files it reads are kept for 1 day. After that, re-run the whole
   workflow.
3. **Fix.** A bug found in the beta that the previous stable release did not
   have is fixed by a PR against `stable/X.Y` (see the admission test). It is not
   fixed on `master` first and cherry-picked. A defect the previous release also
   had goes to `master`.
4. **Re-beta.** Each batch of fixes becomes the next beta: a release PR sets
   `X.Y.0~beta(N+1)`, adds its notes file, and the merge commit is tagged. Merge
   down after every beta, so each merge down stays small.
5. **Promote.** When the promotion criteria below hold, `/bump-release` runs on
   `stable/X.Y`: `VERSION` becomes `X.Y.0`,
   `python3 scripts/changelog-fragments.py --release X.Y.0 --date YYYY-MM-DD`
   writes the dated `CHANGELOG.md` section and deletes the fragments, and the
   merge commit is tagged `vX.Y.0`. `release.yml` makes a normal (Latest)
   release. It refuses a stable tag on a commit that is not on `stable/X.Y` or
   `master`, so a tag on an unmerged branch publishes nothing.
6. **Final merge down.** Merge `stable/X.Y` into `master` once more. It carries
   the dated changelog section, the new `VERSION`, badge, `pubspec.yaml`
   version and `kAraAppVersion` (the exception above), and the deleted fragments. If `master`
   touched the same lines as a stable fix, the maintainer resolves the conflict
   by hand.
7. **Hotfix.** A regression in a stable release becomes `X.Y.1` on the same
   branch: fixed on `stable/X.Y`, released, then merged down. No beta round is
   needed unless the maintainer wants one. If `stable/X.(Y+1)` already exists,
   merge the hotfix into both it and `master`, as two PRs with two heads
   (`merge-down/X.Y-to-master` and `merge-down/X.Y-to-X.(Y+1)`).
8. **Retire.** `stable/X.Y` keeps getting hotfixes while the next branch is in
   beta. It retires when the next minor or major is promoted, not when the next
   branch is cut. A retired branch stays for history and gets no more tags.

## Milestones

A release has one open GitHub milestone at a time, named for the next tag
(`vX.Y.Z-beta.N`, then `vX.Y.Z`). It holds everything that tag waits on: the
P1 and P2 fixes, the hardware checks (one issue per check), regressions found
during the betas, and any fix a maintainer admits to the stable branch by name.

- The tag is pushed only when the milestone has no open items.
- When the tag is pushed, close the milestone and open the next one for the
  next tag (the next beta, or `vX.Y.Z` itself). Move any item that waits for
  that next tag into it.
- Features never go on a release milestone. They ship from `master` in the
  next minor.

## Promotion criteria

All of these hold before a beta is promoted to stable:

- At least 14 days since the last beta tag, with no open regression on the
  `vX.Y.Z` milestone.
- For a major release (`X.0.0`), also at least 28 days since its first beta
  tag, so a major release spends at least four weeks in beta.
- At least one full night on the rig by a maintainer with the final beta.
- No open issue on the `vX.Y.Z` milestone. Ara has no ConformU step
  (that is AlpacaBridge's driver test); its hardware checks are the issues on
  this milestone.

A hotfix needs none of these.

## What a release contains

A GitHub Release for tag `vX.Y.Z` (or `vX.Y.Z-beta.N`, marked pre-release) holds:

- **The notes**: `docs/releases/<semver>.md`, written in plain language (see
  [releases/README.md](releases/README.md)), with a link to the
  `CHANGELOG.md` section.
- **`openastro-ara-<semver>-source.tar.gz`**: the full source with every git
  submodule (`third_party/erfa`, `third_party/supernovas`,
  `third_party/astap`), unpacking into one folder `openastro-ara-<semver>/`.
  `scripts/source-archive.sh` builds it, the same way every time.
- **`openastro-ara-<semver>-source.tar.gz.sha256`**: its checksum.
- **`openastroara-client-<semver>-linux-x86_64.tar.gz`**: the ready-made Linux app.
- **`openastroara-client-<semver>-windows-x64-setup.exe`** and
  **`openastroara-client-<semver>-windows-arm64-setup.exe`**: the installers of the Windows
  app, for the two kinds of processor.

Each app has its `.sha256`. [INSTALL_APP.md](INSTALL_APP.md) says how to install it. The apps
come some minutes after the rest.

GitHub also adds its own "Source code (zip)" and "(tar.gz)" links to every
release. **Do not use them**: they leave out the submodules, so the build fails.

There is no ready-made app for macOS, Android and iOS yet.

An app never holds up the rest: `release.yml` publishes the Release and starts apt
without waiting for it. If the build of an app fails, the run is red and the Release has only
the other apps. Then choose "Re-run failed jobs": that builds the app again and adds it. An app
that is already on the Release stays, because two builds of one commit do not give the same file.

**The server package is not on the GitHub Release.** It is only on apt (next
section).

A published release is never changed, and a fix gets the next version number. A
re-run of the workflow uploads only what is missing or did not finish uploading.
If the Release was made from another commit (the tag was moved), the run stops
with an error and changes nothing on it: use the next version.

### The package and the apt repository

`openastroara-server` is Ara Server for the rig's computer (64-bit ARM, Debian 13
trixie or newer), with the plate solver and the sky catalogs inside. It is
published on <https://apt.openastro.net> and nowhere else.
[DEPLOY.md](DEPLOY.md#quick-start) says how to install it. **There is no Ara
release on apt yet.**

The package is built twice, each time from the tag:

1. `release.yml` builds it as a check, installs it on a clean Debian and starts
   the server. If that fails, there is no Release. The package is thrown away.
2. The apt repository (`open-astro/apt-openastro-net`) builds it again, tries it
   the same way, signs its lists and publishes it. A beta goes to the beta area
   and a stable release to the main one.

A version that is on apt is never built again, so never move a tag that is out.

The apt repository releases a tag only when all of this holds. Each is a contract
between the two repositories, so change none of them here alone:

- The tag is exactly `vX.Y.Z` or `vX.Y.Z-beta.N`. This repository also has many
  old tags from NINA; the next rule keeps them out, whatever their name is.
- `VERSION` of the tagged commit says that version, in its own spelling
  (`1.0.0~beta1` for `v1.0.0-beta.1`). It is also the version of the package.
- The version is newer than every version that is on apt or was taken off it. Betas
  count apart from stable releases. So once `1.1.0` is out, a tag `v1.0.2` is ignored.
- The commit is on `stable/X.Y`. For a stable release `master` will do too.
- The job "Publish the GitHub Release" of `release.yml` passed for that tag and
  commit.
- `packaging/build-release.sh --install-deps` and then
  `packaging/build-release.sh <folder>` build the package as root on Debian
  trixie, and leave `openastroara-server_<VERSION>_arm64.deb` in that folder.

After it publishes a Release, `release.yml` starts the apt repository's release
run: target `server-beta` for a beta, `server` for a stable release. That takes
about 20 minutes. It needs the repository variable `APT_RELEASE_APP_CLIENT_ID` and
the secret `APT_RELEASE_APP_PRIVATE_KEY`, and is skipped while the variable is not
set. The apt repository also looks for new releases by itself every few hours, so
when the start is skipped or fails, the package only arrives later. Do not tag
again for it.

### The Guider of a release

The Guider has its own repository and its own version numbers. Its number never goes back to Ara's:
apt takes a lower number for an older version, and Ara reads the number to know what the Guider can do.

Instead, each release of Ara Server names the Guider that it was tested with, in
`packaging/debian/DEBIAN/control.template`:

```
Recommends: alpacabridge, openastro-guider (>= 3.2.0~)
```

So `apt upgrade` and `apt install openastroara-server` bring a Guider that is too old up to date together
with Ara Server. A rig without a Guider still gets Ara Server. The `~` also lets a test build of that
version in. There is no `Breaks` on purpose: with one, apt removes the Guider when the newer one is not
on apt yet, and an update that the app sends to the rig fails.

**The Guider goes on apt first.** Until then `apt upgrade` keeps the old Ara Server.

### The Windows installers of the app

`packaging/client/windows/build.ps1` makes the installer
`openastroara-client-<semver>-windows-x64-setup.exe`, or `-arm64-`, from a release build
([RUNNING.md](RUNNING.md#windows)). CI makes and tries both on each client pull request and throws
them away. `release.yml` does the same for a release and puts both on it.

They are not signed, so Windows SmartScreen warns the person who starts one. To sign, set
`ARA_SIGN_COMMAND` before the script runs; its first lines say how. That one setting covers the
app, the installer and the uninstaller.

### The Linux packages of the app

`packaging/client/build.sh` makes a tarball, a `.deb`, a `.rpm` and an Arch package of the
app from a release build ([RUNNING.md](RUNNING.md#linux)). CI makes them on each client pull
request, tries them on each supported distro and throws them away. `release.yml` does the same
for a release and puts **only the tarball** on it. Nothing publishes the packages, and they are
not signed. A `.deb` never goes on a GitHub Release. Publishing the packages is a maintainer's
decision that is still to come.

`packaging/client/aur/PKGBUILD` is the recipe for the Arch User Repository. It installs the
app from the tarball `openastroara-client-<semver>-linux-x86_64.tar.gz` on the GitHub
Release of its version. It waits for the first release that has this tarball, so its
`sha256sums` says `SKIP`, which checks nothing. **Before you publish the recipe**, for each
release:

1. Set `_version` to the version of the release, as in its tag without the `v`.
2. Put the checksum of the published tarball in `sha256sums`, in place of `SKIP`:
   `sha256sum openastroara-client-<semver>-linux-x86_64.tar.gz`. Never publish the recipe with
   `SKIP`.
3. On Arch, run `makepkg` and `namcap PKGBUILD` in its folder, and write the metadata:
   `makepkg --printsrcinfo > .SRCINFO`.

### Telling the apps that a newer version is out

Once a day the app asks `https://updates.openastro.net/ara.json` for the newest version, and
shows a message with a link to the releases page. The file is on the website, not in this
repository, and a maintainer uploads it by hand:

```json
{"stable": "0.9.0", "beta": "0.10.0-beta.1"}
```

- Put the new version in `beta` or in `stable`, spelled as in the tag without the `v`. Keep the
  other one. Leave out `stable` until there is a stable release.
- **Upload it after the ready-made apps are on the Release**, or people hear of an app that they
  cannot get yet.
- The address must always answer over HTTPS with status 200 and without a redirect. Every app
  that is in use asks this address, so never move it.

## Building a release

You need this for the app on a system other than Linux and Windows, or to build a part yourself. Either download the
tarball and check it:

```bash
sha256sum -c openastro-ara-<version>-source.tar.gz.sha256
tar xzf openastro-ara-<version>-source.tar.gz
cd openastro-ara-<version>
```

or clone the tag with its submodules:

```bash
git clone --branch v<version> --recurse-submodules https://github.com/open-astro/openastro-ara.git
cd openastro-ara
```

Then follow [RUNNING.md](RUNNING.md) to build and run the daemon and the app,
and [DEPLOY.md](DEPLOY.md#build-the-package-yourself) to make the server package.

## The app and the daemon must match

Use the app and the daemon of the **same release**. The app reads the
daemon's version when it connects. When the major or minor number differs (for
example app `1.1.0`, daemon `1.0.2`), the About panel and the first-run screen
say which side is older and what to update, and block nothing: "Ara on the SBC
(1.0.2) is older than this app (1.1.0). Update the SBC in Settings, under
Software & updates." A different patch number (`1.0.1` with `1.0.2`) gets no
warning. A build numbered `0.0.x` is a test build: the app then only says that
the two differ. A version that is not an Ara version gets no warning.

## Dev and CI builds

CI builds a `.deb` from untagged commits for testing only. Its version comes
from `scripts/nightly-version.py`: `<next>~~nightly<YYYYMMDDHHMM>.g<sha7>`, where
`<next>` is the release that code will ship in. The double `~` makes it sort
below that release's first beta too. On `stable/X.Y` between betas (VERSION
`X.Y.Z~betaN`) it is `X.Y.Z~betaN+nightly<YYYYMMDDHHMM>.g<sha7>`, which sorts
after beta N and before beta N+1. On `master` it is never below `X.(Y+1).0`
once `stable/X.Y` or a `vX.Y.*` tag exists, because `master` is already past
that line. CI builds the package only to prove it builds and keeps no copy
(stored artifacts are billed). Build one locally with `packaging/build-deb.sh`.
These packages are **never published**, on a GitHub Release, on apt or anywhere
else. Only the apt repository publishes a package, and only for a release tag.

## Who does what

The maintainers cut stable branches, tag betas and stable releases, promote,
and merge the merge-down PRs. Contributors send fix PRs against `stable/X.Y`
like any other PR, when the fix passes the admission test.
