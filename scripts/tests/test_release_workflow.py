"""The checks in .github/workflows/release.yml (#2093).

Nothing runs a release workflow before a tag is pushed, and a wrong check there
publishes a Release nobody can take back quietly. These run the workflow's own
shell steps against throwaway repositories and files.
"""

import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
RELEASE = REPO_ROOT / ".github" / "workflows" / "release.yml"

GIT_ENV = {
    "GIT_CONFIG_GLOBAL": "/dev/null",
    "GIT_CONFIG_NOSYSTEM": "1",
    "GIT_AUTHOR_NAME": "t",
    "GIT_AUTHOR_EMAIL": "t@t",
    "GIT_COMMITTER_NAME": "t",
    "GIT_COMMITTER_EMAIL": "t@t",
}


def job(text: str, job_id: str) -> str:
    parts = text.split(f"\n  {job_id}:\n", 1)
    if len(parts) != 2:
        raise AssertionError(f"release.yml has no {job_id} job")
    return re.split(r"\n  [A-Za-z0-9_-]+:\n", parts[1], maxsplit=1)[0]


def job_ids(text: str) -> list:
    return re.findall(r"(?m)^  ([A-Za-z0-9_-]+):$", text.split("\njobs:\n", 1)[1])


def steps(block: str) -> dict:
    out = {}
    for step in block.split("\n      - name: ")[1:]:
        name, _, body = step.partition("\n")
        out[name] = body
    return out


def script(step: str) -> str:
    return textwrap.dedent(step.split("        run: |\n", 1)[1])


class ReleaseWorkflowTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.text = RELEASE.read_text()
        cls.steps = {job_id: steps(job(cls.text, job_id)) for job_id in job_ids(cls.text)}

    def run_step(self, name, cwd, env, job_id="build"):
        bin_dir = Path(cwd) / ".bin"
        bin_dir.mkdir(exist_ok=True)
        tools = {"python3": sys.executable, "sha256sum": shutil.which("sha256sum"),  # /sbin on macOS
                 "jq": shutil.which("jq")}
        for tool, path in tools.items():
            if path and not (bin_dir / tool).exists():
                (bin_dir / tool).symlink_to(path)
        return subprocess.run(
            ["bash", "-c", script(self.steps[job_id][name])],
            cwd=cwd,
            env={"PATH": f"{bin_dir}:/usr/bin:/bin", "HOME": str(cwd), **GIT_ENV, **env},
            capture_output=True,
            text=True,
        )

    def test_release_runs_on_release_tags_and_a_dry_run_dispatch(self):
        on = self.text.split("\non:\n", 1)[1].split("\npermissions:", 1)[0]
        self.assertIn('      - "v[0-9]+.[0-9]+.[0-9]+"\n', on)
        self.assertIn('      - "v[0-9]+.[0-9]+.[0-9]+-beta.[0-9]+"\n', on)
        self.assertIn("  workflow_dispatch:\n    inputs:\n      tag:\n", on)

    def test_only_the_publish_job_can_write_and_only_on_a_tag_push(self):
        self.assertIn("\npermissions: {}\n", self.text)
        self.assertEqual(job_ids(self.text), ["build", "deb", "install", "publish", "apt"])
        publish = job(self.text, "publish")
        for job_id in ("build", "deb"):
            self.assertIn("    permissions:\n      contents: read\n", job(self.text, job_id))
        for job_id in ("install", "apt"):
            self.assertIn("    permissions: {}\n", job(self.text, job_id))
        for job_id in ("build", "deb", "install"):
            self.assertNotRegex(job(self.text, job_id), r"(?m)^\s+[a-z-]+: write")
        self.assertIn("    if: github.event_name == 'push'\n", publish)
        self.assertIn("      contents: write", publish)
        # The publish job runs no repository code: no checkout, only the other jobs' artifacts.
        for job_id in ("install", "publish", "apt"):
            self.assertNotIn("actions/checkout", job(self.text, job_id))
        for job_id in job_ids(self.text):
            self.assertNotRegex(job(self.text, job_id), r"(?m)^\s+(id-token|attestations|packages): write")

    def test_the_apt_job_runs_only_on_a_tag_push_and_can_only_start_a_run_in_the_apt_repository(self):
        apt = job(self.text, "apt")
        self.assertIn("    if: github.event_name == 'push' && vars.APT_RELEASE_APP_CLIENT_ID != ''\n", apt)
        self.assertIn("    needs: [build, publish]\n", apt)
        # The one write is the App token's, for Actions in the apt repository.
        self.assertEqual(re.findall(r"(?m)^\s+(\S+): write", apt), ["permission-actions"])
        self.assertIn("          repositories: apt-openastro-net\n", apt)

    def test_a_failed_apt_start_leaves_the_release_run_green_and_says_the_release_is_out(self):
        self.assertIn("    continue-on-error: true\n", job(self.text, "apt"))
        step = self.steps["apt"]["Say what a failure here means"]
        self.assertIn("        if: failure()\n", step)
        with tempfile.TemporaryDirectory() as tmp:
            r = self.run_step("Say what a failure here means", tmp, {"RELEASE_TAG": "v1.0.0"}, "apt")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("v1.0.0 is published and complete", r.stdout)
        self.assertIn("Do not tag again", r.stdout)

    def test_a_beta_goes_to_the_apt_beta_target_and_a_stable_release_to_the_stable_one(self):
        for prerelease, target in (("true", "server-beta"), ("false", "server")):
            with self.subTest(prerelease=prerelease), tempfile.TemporaryDirectory() as tmp:
                self.fake_gh(tmp)
                r = self.run_step("Start the apt Release workflow", tmp,
                                  {"RELEASE_TAG": "v1.0.0", "PRERELEASE": prerelease}, "apt")
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual((Path(tmp) / "gh.log").read_text().splitlines(), [
                    f"workflow run release.yml --repo open-astro/apt-openastro-net --ref main -f targets={target}"])

    def test_the_release_waits_for_a_package_that_was_installed_and_started(self):
        self.assertIn("    needs: build\n", job(self.text, "deb"))
        self.assertIn("    needs: [build, deb]\n", job(self.text, "install"))
        self.assertIn("    needs: [build, install]\n", job(self.text, "publish"))
        self.assertIn("      image: debian:trixie\n", job(self.text, "install"))

    def test_the_package_gets_the_file_name_and_checksum_apt_looks_for(self):
        # build-deb.sh names the file after the Debian version; apt looks for the tag without its v.
        for deb_version, semver in (("1.0.0~beta1", "1.0.0-beta.1"), ("1.0.0", "1.0.0")):
            with self.subTest(semver=semver), tempfile.TemporaryDirectory() as tmp:
                dist = Path(tmp) / "dist"
                dist.mkdir()
                (dist / f"openastroara-server_{deb_version}_arm64.deb").write_bytes(b"package")
                r = self.run_step("Name the files the way apt expects", tmp,
                                  {"DEB_VERSION": deb_version, "SEMVER": semver}, "deb")
                self.assertEqual(r.returncode, 0, r.stderr)
                deb = f"openastroara-server_{semver}_arm64.deb"
                self.assertEqual(sorted(p.name for p in dist.iterdir()), [deb, deb + ".sha256"])
                self.assertEqual((dist / (deb + ".sha256")).read_text(),
                                 f"{hashlib.sha256(b'package').hexdigest()}  {deb}\n")

    def fake_gh(self, tmp, attached=None, draft=False):
        """A gh that logs its arguments. `attached` is what an existing Release holds (None: no Release):
        the content of each file, or CUT_OFF for a file whose upload broke off."""
        bin_dir = Path(tmp) / ".bin"
        bin_dir.mkdir(exist_ok=True)
        view = "exit 1"
        if attached is not None:
            # The fields and values of a real `gh release view --json isDraft,assets`.
            assets = [{"name": name, "state": "starter", "size": 0, "digest": None} if content is self.CUT_OFF else
                      {"name": name, "state": "uploaded", "size": len(content),
                       "digest": "sha256:" + hashlib.sha256(content).hexdigest()}
                      for name, content in attached.items()]
            (Path(tmp) / "view.json").write_text(json.dumps({"isDraft": draft, "assets": assets}))
            view = f'case "$*" in *" --json isDraft,assets") cat "{tmp}/view.json"; exit 0;; *) exit 2;; esac'
        gh = bin_dir / "gh"
        gh.write_text(f'#!/bin/sh\n[ "$1 $2" != "release view" ] || {{ {view}; }}\necho "$*" >> "{tmp}/gh.log"\n')
        gh.chmod(0o755)

    def files(self, source=b"source", package=b"package"):
        """The four files of a Release, by name, for this source and this package."""
        files = {}
        for name, content in ((self.TARBALL, source), (self.DEB, package)):
            files[name] = content
            files[name + ".sha256"] = f"{hashlib.sha256(content).hexdigest()}  {name}\n".encode()
        return files

    def publish(self, tmp, attached=None, draft=False, prerelease="true", damage=None):
        """Runs the publish step for v1.0.0-beta.1 and returns its result and the gh commands it ran."""
        release = Path(tmp) / "release"
        release.mkdir()
        for name, content in self.files().items():
            (release / name).write_bytes(content)
        if damage:
            (release / damage).write_bytes(b"cut off")
        self.fake_gh(tmp, attached, draft)
        r = self.run_step("Create or update the release", tmp,
                          {"RELEASE_TAG": "v1.0.0-beta.1", "SEMVER": "1.0.0-beta.1", "PRERELEASE": prerelease,
                           "GITHUB_REPOSITORY": "open-astro/openastro-ara"}, "publish")
        log = Path(tmp) / "gh.log"
        return r, log.read_text().splitlines() if log.exists() else []

    def uploaded(self, gh):
        """The files the publish step sent to a Release that already existed; it always ends with the edit."""
        self.assertTrue(gh and gh[-1].startswith("release edit v1.0.0-beta.1 "), gh)
        self.assertIn("--draft=false", gh[-1])
        for command in gh[:-1]:
            self.assertTrue(command.startswith("release upload v1.0.0-beta.1 "), command)
            self.assertIn(" --clobber ", command)
        self.assertLess(len(gh), 3, gh)
        return [a.removeprefix("release/") for command in gh[:-1] for a in command.split() if a.startswith("release/")]

    TARBALL = "openastro-ara-1.0.0-beta.1-source.tar.gz"
    DEB = "openastroara-server_1.0.0-beta.1_arm64.deb"
    CUT_OFF = None

    def test_a_new_release_appears_with_all_four_files_at_once(self):
        with tempfile.TemporaryDirectory() as tmp:
            r, gh = self.publish(tmp)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(len(gh), 1, gh)
        self.assertTrue(gh[0].startswith("release create v1.0.0-beta.1 "), gh[0])
        self.assertIn("--verify-tag", gh[0])
        self.assertIn("--prerelease=true", gh[0])
        files = [a for a in gh[0].split() if a.startswith("release/") and not a.endswith(".md")]
        self.assertEqual(files, [f"release/{n}" for n in
                                 (self.TARBALL, self.TARBALL + ".sha256", self.DEB, self.DEB + ".sha256")])

    def test_a_package_that_is_not_the_one_built_is_never_published(self):
        with tempfile.TemporaryDirectory() as tmp:
            r, gh = self.publish(tmp, damage=self.DEB)
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(gh, [])

    def test_a_rerun_from_the_same_commit_keeps_the_published_package(self):
        # Two builds of one commit give two packages. The one that is out stays, with its own checksum.
        out = self.files(package=b"package of the first run")
        with_a_wrong_checksum = {**out, self.DEB + ".sha256": self.files()[self.DEB + ".sha256"]}
        without_a_checksum = {name: content for name, content in out.items() if name != self.DEB + ".sha256"}
        for attached, sent in ((out, []), (with_a_wrong_checksum, [self.DEB + ".sha256"]),
                               (without_a_checksum, [self.DEB + ".sha256"])):
            with self.subTest(sent=sent, attached=sorted(attached)), tempfile.TemporaryDirectory() as tmp:
                r, gh = self.publish(tmp, attached=attached)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(self.uploaded(gh), sent)
                self.assertEqual((Path(tmp) / "release" / (self.DEB + ".sha256")).read_bytes(), out[self.DEB + ".sha256"])

    def test_a_file_whose_upload_broke_off_is_uploaded_again(self):
        # GitHub keeps the name of such a file, so the name alone does not say that it is there.
        first_run = self.files(package=b"package of the first run")
        for cut_off, sent in (([self.DEB], [self.DEB, self.DEB + ".sha256"]),
                              ([self.TARBALL + ".sha256"], [self.TARBALL + ".sha256"]),
                              ([self.TARBALL, self.DEB], [self.TARBALL, self.DEB, self.DEB + ".sha256"])):
            with self.subTest(cut_off=cut_off), tempfile.TemporaryDirectory() as tmp:
                r, gh = self.publish(tmp, attached={**first_run, **dict.fromkeys(cut_off, self.CUT_OFF)}, draft=True)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(self.uploaded(gh), sent)

    def test_a_draft_that_does_not_show_its_commit_gets_every_file_again(self):
        # The package is up and the source is not. Nobody could download from a draft, so nothing is lost.
        other = self.files(source=b"other source", package=b"other package")
        for attached in ({self.DEB: other[self.DEB]}, {**other, self.TARBALL: self.CUT_OFF}):
            with self.subTest(attached=sorted(attached)), tempfile.TemporaryDirectory() as tmp:
                r, gh = self.publish(tmp, attached=attached, draft=True)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(self.uploaded(gh), list(self.files()))

    def test_a_release_made_from_another_commit_is_not_touched(self):
        # A tag that was deleted and pushed again at another commit.
        other = self.files(source=b"other source", package=b"other package")
        no_source = {name: content for name, content in other.items() if name != self.TARBALL}
        for attached, draft in ((other, False), (other, True), (no_source, False)):
            with self.subTest(attached=sorted(attached), draft=draft), tempfile.TemporaryDirectory() as tmp:
                r, gh = self.publish(tmp, attached=attached, draft=draft)
                self.assertNotEqual(r.returncode, 0)
                self.assertEqual(gh, [])
                self.assertIn("release the next version instead", r.stdout)

    BRANCH_CHECK = "Require the tag on a branch it may be released from"

    def git_repo(self, root):
        def git(*args):
            return subprocess.run(["git", *args], cwd=root, env={"PATH": "/usr/bin:/bin", "HOME": str(root), **GIT_ENV},
                                  check=True, capture_output=True, text=True).stdout.strip()

        git("init", "-q", "-b", "master")
        git("commit", "-q", "--allow-empty", "-m", "base")
        return git

    def test_a_beta_tag_must_sit_on_its_own_stable_branch(self):
        with tempfile.TemporaryDirectory() as tmp:
            git = self.git_repo(tmp)
            git("checkout", "-q", "-b", "stable/1.0")
            git("commit", "-q", "--allow-empty", "-m", "beta")
            on_stable = git("rev-parse", "HEAD")
            git("update-ref", "refs/remotes/origin/stable/1.0", on_stable)
            git("checkout", "-q", "master")
            git("commit", "-q", "--allow-empty", "-m", "master only")
            master_only = git("rev-parse", "HEAD")
            git("update-ref", "refs/remotes/origin/stable/1.1", master_only)
            env = {"RELEASE_TAG": "v1.0.0-beta.1", "STABLE_BRANCH": "stable/1.0", "PRERELEASE": "true"}

            git("checkout", "-q", "--detach", on_stable)
            r = self.run_step(self.BRANCH_CHECK, tmp, env)
            self.assertEqual(r.returncode, 0, r.stderr)

            # On master, and so on the newer stable/1.1 cut from it, but not on stable/1.0.
            git("checkout", "-q", "--detach", master_only)
            r = self.run_step(self.BRANCH_CHECK, tmp, env)
            self.assertNotEqual(r.returncode, 0)
            self.assertIn("is not on stable/1.0", r.stderr)

            r = self.run_step(self.BRANCH_CHECK, tmp,
                              {"RELEASE_TAG": "v1.2.0-beta.1", "STABLE_BRANCH": "stable/1.2", "PRERELEASE": "true"})
            self.assertNotEqual(r.returncode, 0)
            self.assertIn("there is no stable/1.2", r.stderr)

    def test_a_stable_tag_must_sit_on_its_own_stable_branch_or_on_master(self):
        with tempfile.TemporaryDirectory() as origin, tempfile.TemporaryDirectory() as tmp:
            git = self.git_repo(origin)
            base, commits = git("rev-parse", "HEAD"), {}
            for branch in ("master", "stable/1.0", "stable/1.1", "release/1.0.0"):
                git("checkout", "-q", "-B", branch, base)
                git("commit", "-q", "--allow-empty", "-m", branch)
                commits[branch] = git("rev-parse", "HEAD")

            # What actions/checkout fetches with fetch-depth: 0.
            checkout = subprocess.run(
                ["bash", "-c", 'git init -q . && git fetch -q "$1" "+refs/heads/*:refs/remotes/origin/*"', "-", origin],
                cwd=tmp, env={"PATH": "/usr/bin:/bin", "HOME": tmp, **GIT_ENV}, capture_output=True, text=True)
            self.assertEqual(checkout.returncode, 0, checkout.stderr)
            env = {"RELEASE_TAG": "v1.0.0", "STABLE_BRANCH": "stable/1.0", "PRERELEASE": "false"}
            for branch, allowed in (("stable/1.0", True), ("master", True), ("stable/1.1", False), ("release/1.0.0", False)):
                with self.subTest(branch=branch):
                    subprocess.run(["git", "checkout", "-q", "--detach", commits[branch]], cwd=tmp, check=True,
                                   env={"PATH": "/usr/bin:/bin", "HOME": tmp, **GIT_ENV})
                    # The release PR's branch still exists on origin; that does not make the commit a merged one.
                    r = self.run_step(self.BRANCH_CHECK, tmp, env)
                    self.assertEqual(r.returncode == 0, allowed, r.stdout + r.stderr)
                    self.assertIn(f"v1.0.0 is on {branch}." if allowed else "is not on stable/1.0 or master",
                                  r.stdout if allowed else r.stderr)

    def test_the_branch_check_has_every_branch_and_runs_for_every_pushed_tag(self):
        self.assertIn("          fetch-depth: 0\n", self.steps["build"]["Checkout (full history, every submodule)"])
        # A dry run of a stable tag may come from a branch that is not merged yet; it publishes nothing.
        self.assertIn("        if: github.event_name == 'push' || steps.tag.outputs.prerelease == 'true'\n",
                      self.steps["build"][self.BRANCH_CHECK])

    def test_the_tag_must_match_the_version_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "scripts").mkdir()
            # version.py --check has its own tests; here it only has to be called.
            (root / "scripts" / "version.py").write_text("import sys\nprint('checked ' + ' '.join(sys.argv[1:]))\n")
            (root / "VERSION").write_text("1.0.0~beta1\n")
            ok = self.run_step("Verify tag matches VERSION", tmp,
                               {"RELEASE_TAG": "v1.0.0-beta.1", "TAG_VERSION": "1.0.0~beta1", "PRERELEASE": "true"})
            self.assertEqual(ok.returncode, 0, ok.stderr)
            self.assertIn("checked --check", ok.stdout)
            bad = self.run_step("Verify tag matches VERSION", tmp,
                                {"RELEASE_TAG": "v1.0.0-beta.2", "TAG_VERSION": "1.0.0~beta2", "PRERELEASE": "true"})
            self.assertNotEqual(bad.returncode, 0)
            self.assertIn("VERSION file holds 1.0.0~beta1", bad.stderr)

    def notes_tree(self, tmp):
        root = Path(tmp)
        (root / "scripts").mkdir()
        (root / "scripts" / "changelog-section.py").write_text(
            (REPO_ROOT / "scripts" / "changelog-section.py").read_text())
        (root / "docs" / "releases").mkdir(parents=True)
        return root

    def notes_env(self, tag):
        semver = tag[1:]
        return {"RELEASE_TAG": tag, "SEMVER": semver, "NOTES_NAME": semver + ".md",
                "PRERELEASE": "true" if "-beta." in tag else "false", "GITHUB_REPOSITORY": "open-astro/openastro-ara"}

    def test_the_notes_say_how_to_install_the_server(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self.notes_tree(tmp)
            (root / "docs" / "releases" / "1.0.0-beta.1.md").write_text("Plain words about the beta.")
            r = self.run_step("Build release notes", tmp, self.notes_env("v1.0.0-beta.1"))
            self.assertEqual(r.returncode, 0, r.stderr)
            notes = (root / "release" / "release-notes.md").read_text()
        self.assertIn("Install Ara Server on the rig: https://github.com/open-astro/openastro-ara/blob/"
                      "v1.0.0-beta.1/docs/DEPLOY.md#quick-start\n", notes)
        self.assertIn("openastroara-server_1.0.0-beta.1_arm64.deb", notes)
        self.assertRegex((REPO_ROOT / "docs" / "DEPLOY.md").read_text(), r"(?m)^## Quick start$")

    def test_a_beta_needs_its_notes_file_and_links_how_to_build_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self.notes_tree(tmp)
            env = self.notes_env("v1.0.0-beta.1")
            missing = self.run_step("Build release notes", tmp, env)
            self.assertNotEqual(missing.returncode, 0)
            self.assertIn("needs docs/releases/1.0.0-beta.1.md", missing.stderr)

            (root / "docs" / "releases" / "1.0.0-beta.1.md").write_text("Plain words about the beta.")
            r = self.run_step("Build release notes", tmp, env)
            self.assertEqual(r.returncode, 0, r.stderr)
            notes = (root / "release" / "release-notes.md").read_text()
            self.assertTrue(notes.startswith("Plain words about the beta.\n"))
            self.assertIn("This is a beta", notes)
            self.assertIn(
                "Build it from source: https://github.com/open-astro/openastro-ara/blob/v1.0.0-beta.1/"
                "docs/RELEASES.md#building-a-release\n", notes)
            self.assertIn("openastro-ara-1.0.0-beta.1-source.tar.gz", notes)

    def test_a_stable_release_needs_its_dated_changelog_section(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = self.notes_tree(tmp)
            env = self.notes_env("v1.0.0")
            (root / "CHANGELOG.md").write_text("# Changelog\n\n## [0.0.1] - 2026-11-19\n\n- Old.\n")
            missing = self.run_step("Build release notes", tmp, env)
            self.assertNotEqual(missing.returncode, 0)
            # Plain-language notes do not stand in for the uncut section.
            (root / "docs" / "releases" / "1.0.0.md").write_text("Plain words about 1.0.\n")
            missing = self.run_step("Build release notes", tmp, env)
            self.assertNotEqual(missing.returncode, 0)
            (root / "docs" / "releases" / "1.0.0.md").unlink()

            (root / "CHANGELOG.md").write_text("# Changelog\n\n## [1.0.0] - 2026-12-01\n\n### Added\n\n- A thing.\n")
            from_changelog = self.run_step("Build release notes", tmp, env)
            self.assertEqual(from_changelog.returncode, 0, from_changelog.stderr)
            notes = (root / "release" / "release-notes.md").read_text()
            self.assertIn("- A thing.", notes)
            self.assertIn("Build it from source: https://github.com/open-astro/openastro-ara/blob/v1.0.0/", notes)

            (root / "docs" / "releases" / "1.0.0.md").write_text("Plain words about 1.0.\n")
            from_notes = self.run_step("Build release notes", tmp, env)
            self.assertEqual(from_notes.returncode, 0, from_notes.stderr)
            notes = (root / "release" / "release-notes.md").read_text()
            self.assertTrue(notes.startswith("Plain words about 1.0.\n"))
            self.assertNotIn("- A thing.", notes)
            self.assertIn(
                "Full technical changelog: https://github.com/open-astro/openastro-ara/blob/v1.0.0/"
                "CHANGELOG.md#100---2026-12-01\n", notes)


if __name__ == "__main__":
    unittest.main()
