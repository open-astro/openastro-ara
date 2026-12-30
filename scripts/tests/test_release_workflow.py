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

    def test_only_the_publish_jobs_can_write_and_only_on_a_tag_push(self):
        self.assertIn("\npermissions: {}\n", self.text)
        self.assertEqual(job_ids(self.text), ["build", "package", "publish", "apt", "linux-app", "windows-app", "publish-apps"])
        for job_id in ("build", "package", "linux-app", "windows-app"):
            self.assertIn("    permissions:\n      contents: read\n", job(self.text, job_id))
            self.assertNotRegex(job(self.text, job_id), r"(?m)^\s+[a-z-]+: write")
        self.assertIn("    permissions: {}\n", job(self.text, "apt"))
        for job_id, on_a_tag in (("publish", "    if: github.event_name == 'push'\n"),
                                 ("publish-apps", "    if: ${{ !cancelled() && github.event_name == 'push' && ")):
            self.assertIn(on_a_tag, job(self.text, job_id))
            self.assertEqual(re.findall(r"(?m)^\s+(\S+): write", job(self.text, job_id)), ["contents"])
        # These run no repository code: no checkout, only the artifacts of the jobs before them.
        for job_id in ("publish", "publish-apps", "apt"):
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
        self.assertIn("    needs: build\n", job(self.text, "package"))
        self.assertIn("    needs: [build, package]\n", job(self.text, "publish"))
        with tempfile.TemporaryDirectory() as tmp:
            docker = Path(tmp) / ".bin" / "docker"
            docker.parent.mkdir()
            docker.write_text(f'#!/bin/sh\nprintf "%s\\n" "$*" >> "{tmp}/docker.log"\n')
            docker.chmod(0o755)
            for name in ("Build the package", "Install it on a clean Debian and start the server"):
                r = self.run_step(name, tmp, {"DEB_VERSION": "1.0.0~beta1"}, "package")
                self.assertEqual(r.returncode, 0, r.stderr)
            build, install = (Path(tmp) / "docker.log").read_text().split("\nrun ")
        # Two containers, so nothing that the build needed can hide what the package does not ask for.
        self.assertIn(" debian:trixie ", build)
        self.assertIn("packaging/build-release.sh ./dist", build)
        self.assertIn(" debian:trixie bash /src/packaging/try-package.sh "
                      "/src/dist/openastroara-server_1.0.0~beta1_arm64.deb", install)

    def test_the_server_package_is_public_nowhere_but_on_apt(self):
        # On a public repository anybody can download an artifact, so the package must not be one either.
        uploads = [name for job_id in job_ids(self.text) for name, step in self.steps[job_id].items()
                   if "actions/upload-artifact@" in step]
        self.assertEqual(uploads, ["Keep the release files for the publish job", "Keep the app for the publish-apps job",
                                   "Keep the installer for the publish-apps job"])
        self.assertIn("          path: release/\n          if-no-files-found: error\n          retention-days: 1 ",
                      self.steps["build"][uploads[0]])
        for job_id in ("build", "publish", "publish-apps"):
            self.assertNotIn(".deb", job(self.text, job_id))
        # The app's own .deb is made next to its tarball. Only the tarball gets into the artifact.
        self.assertIn("          path: app/\n", self.steps["linux-app"][uploads[1]])
        with tempfile.TemporaryDirectory() as tmp:
            packages = Path(tmp) / "packages"
            packages.mkdir()
            for name in (self.APP, "openastroara-client_1.0.0~beta1_amd64.deb", "openastroara-client-1.0.0~beta1-1.x86_64.rpm"):
                (packages / name).write_bytes(b"app")
            r = self.run_step("Take the tarball", tmp, {"SEMVER": "1.0.0-beta.1", "RUNNER_TEMP": tmp}, "linux-app")
            self.assertEqual(r.returncode, 0, r.stderr)
            taken = {p.name: p.read_bytes() for p in (Path(tmp) / "app").iterdir()}
        self.assertEqual(taken, self.app_files())

    def test_the_names_that_the_apt_repository_looks_for_stay(self):
        # open-astro/apt-openastro-net releases a tag only when this job passed for it, and builds
        # the package with this script. A rename has to be made there first.
        self.assertRegex(job(self.text, "publish"), r"\A    name: Publish the GitHub Release(  #.*)?\n")
        self.assertEqual((REPO_ROOT / "packaging" / "build-release.sh").stat().st_mode & 0o111, 0o111)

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
            view = f'case "$*" in *" --json isDraft,assets"|*" --json assets") cat "{tmp}/view.json"; exit 0;; *) exit 2;; esac'
        gh = bin_dir / "gh"
        gh.write_text(f'#!/bin/sh\n[ "$1 $2" != "release view" ] || {{ {view}; }}\necho "$*" >> "{tmp}/gh.log"\n')
        gh.chmod(0o755)

    def files(self, source=b"source"):
        """The files of a Release, by name, for this source."""
        return {self.TARBALL: source,
                self.TARBALL + ".sha256": f"{hashlib.sha256(source).hexdigest()}  {self.TARBALL}\n".encode()}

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
    CUT_OFF = None

    def test_a_new_release_appears_with_all_its_files_at_once(self):
        with tempfile.TemporaryDirectory() as tmp:
            r, gh = self.publish(tmp)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(len(gh), 1, gh)
        self.assertTrue(gh[0].startswith("release create v1.0.0-beta.1 "), gh[0])
        self.assertIn("--verify-tag", gh[0])
        self.assertIn("--prerelease=true", gh[0])
        files = [a for a in gh[0].split() if a.startswith("release/") and not a.endswith(".md")]
        self.assertEqual(files, [f"release/{n}" for n in (self.TARBALL, self.TARBALL + ".sha256")])

    def test_a_tarball_that_is_not_the_one_built_is_never_published(self):
        with tempfile.TemporaryDirectory() as tmp:
            r, gh = self.publish(tmp, damage=self.TARBALL)
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(gh, [])

    def test_a_rerun_uploads_only_what_is_missing_or_broke_off(self):
        # GitHub keeps the name of a file whose upload broke off, so the name alone does not say
        # that it is there.
        whole, checksum = self.files(), self.TARBALL + ".sha256"
        for attached, draft, sent in ((whole, False, []),
                                      ({self.TARBALL: whole[self.TARBALL]}, False, [checksum]),
                                      ({**whole, checksum: self.CUT_OFF}, True, [checksum]),
                                      ({self.TARBALL: self.CUT_OFF}, True, [self.TARBALL, checksum])):
            with self.subTest(attached=sorted(attached), sent=sent), tempfile.TemporaryDirectory() as tmp:
                r, gh = self.publish(tmp, attached=attached, draft=draft)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(self.uploaded(gh), sent)

    def test_a_draft_from_another_commit_gets_the_files_of_this_one(self):
        # Nobody could download from a draft, so nothing is lost.
        with tempfile.TemporaryDirectory() as tmp:
            r, gh = self.publish(tmp, attached=self.files(source=b"other source"), draft=True)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.uploaded(gh), list(self.files()))

    def test_a_release_made_from_another_commit_is_not_touched(self):
        # A tag that was deleted and pushed again at another commit.
        other = self.files(source=b"other source")
        no_source = {name: content for name, content in other.items() if name != self.TARBALL}
        for attached in (other, no_source):
            with self.subTest(attached=sorted(attached)), tempfile.TemporaryDirectory() as tmp:
                r, gh = self.publish(tmp, attached=attached)
                self.assertNotEqual(r.returncode, 0)
                self.assertEqual(gh, [])
                self.assertIn("release the next version instead", r.stdout)

    APP = "openastroara-client-1.0.0-beta.1-linux-x86_64.tar.gz"

    def app_files(self, content=b"app"):
        return {self.APP: content, self.APP + ".sha256": f"{hashlib.sha256(content).hexdigest()}  {self.APP}\n".encode()}

    def publish_apps(self, tmp, attached, damage=False):
        """Runs the step that adds the apps, and returns its result, the files it sent and its folder's content."""
        apps = Path(tmp) / "apps"
        apps.mkdir()
        for name, content in self.app_files().items():
            (apps / name).write_bytes(content)
        if damage:
            (apps / self.APP).write_bytes(b"cut off")
        self.fake_gh(tmp, attached)
        r = self.run_step("Add the apps to the release", tmp,
                          {"RELEASE_TAG": "v1.0.0-beta.1", "GITHUB_REPOSITORY": "open-astro/openastro-ara"}, "publish-apps")
        log = Path(tmp) / "gh.log"
        gh = log.read_text().splitlines() if log.exists() else []
        self.assertLess(len(gh), 2, gh)
        for command in gh:
            self.assertTrue(command.startswith("release upload v1.0.0-beta.1 --repo open-astro/openastro-ara --clobber "), command)
        sent = gh[0].split(" --clobber ")[1].split() if gh else []
        return r, sent, {p.name: p.read_bytes() for p in apps.iterdir()}

    def test_the_server_package_never_waits_for_an_app(self):
        for job_id in ("publish", "apt"):
            self.assertNotRegex(re.search(r"(?m)^    needs: .*$", job(self.text, job_id))[0], "app")

    def test_an_app_that_did_not_build_does_not_hold_the_other_apps_up(self):
        apps = job(self.text, "publish-apps")
        self.assertIn("    needs: [publish, linux-app, windows-app]\n", apps)
        # Without a status function a failed need skips the job.
        self.assertIn("    if: ${{ !cancelled() && github.event_name == 'push' && needs.publish.result == 'success' }}\n", apps)
        self.assertIn("          pattern: app-*\n", self.steps["publish-apps"]["Fetch the apps"])
        self.assertIn("      fail-fast: false\n", job(self.text, "windows-app"))

    def test_each_windows_installer_is_made_and_tried_on_its_kind_of_computer_before_it_is_kept(self):
        windows, by_name = job(self.text, "windows-app"), self.steps["windows-app"]
        self.assertEqual(re.findall(r"- arch: (\S+)\n\s+runner: (\S+)\n", windows),
                         [("x64", "windows-latest"), ("arm64", "windows-11-arm")])
        self.assertEqual(list(by_name)[-5:], ["Build the app", "Make the installer", "Install, start and uninstall the app",
                                              "Take the installer", "Keep the installer for the publish-apps job"])
        for name, script_name in (("Make the installer", "build"), ("Install, start and uninstall the app", "try")):
            self.assertIn(f"run: packaging\\client\\windows\\{script_name}.ps1 ", by_name[name])
        self.assertIn("          cache: false ", by_name["Setup Flutter"])
        self.assertIn("          name: app-windows-${{ matrix.arch }}\n", by_name["Keep the installer for the publish-apps job"])

    def test_the_windows_installer_gets_a_checksum_that_fits_it(self):
        name = "openastroara-client-1.0.0-beta.1-windows-arm64-setup.exe"
        for made, taken in ((name, True), (name.replace("arm64", "x64"), False)):
            with self.subTest(made=made), tempfile.TemporaryDirectory() as tmp:
                (Path(tmp) / "installer").mkdir()
                (Path(tmp) / "installer" / made).write_bytes(b"app")
                r = self.run_step("Take the installer", tmp,
                                  {"SEMVER": "1.0.0-beta.1", "ARCH": "arm64", "RUNNER_TEMP": tmp}, "windows-app")
                self.assertEqual(r.returncode == 0, taken, r.stderr)
                if taken:
                    self.assertEqual({p.name: p.read_bytes() for p in (Path(tmp) / "app").iterdir()},
                                     {name: b"app", name + ".sha256": f"{hashlib.sha256(b'app').hexdigest()}  {name}\n".encode()})

    def test_the_linux_app_is_checked_packed_and_started_before_it_is_kept(self):
        names = list(self.steps["linux-app"])
        order = ["Build the app", "Check the app and pack it", "Install and start the app on each distro", "Take the tarball",
                 "Keep the app for the publish-apps job"]
        self.assertEqual(names[-5:], order)
        self.assertNotIn("ARA_SMOKE", self.steps["linux-app"]["Build the app"])
        # A newer Ubuntu would raise the glibc that the app needs.
        self.assertIn("    runs-on: ubuntu-24.04\n", job(self.text, "linux-app"))
        self.assertIn("          cache: false ", self.steps["linux-app"]["Setup Flutter"])

    def test_a_second_run_adds_only_the_app_files_that_are_missing(self):
        whole, checksum = self.app_files(), self.APP + ".sha256"
        source = self.files()
        for attached, sent in ((source, [self.APP, checksum]),
                               ({**source, **whole}, []),
                               ({**source, self.APP: self.CUT_OFF, checksum: whole[checksum]}, [self.APP]),
                               ({**source, self.APP: whole[self.APP], checksum: self.CUT_OFF}, [checksum])):
            with self.subTest(attached=sorted(attached), sent=sent), tempfile.TemporaryDirectory() as tmp:
                r, got, _ = self.publish_apps(tmp, attached)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(got, sent)

    def test_an_app_that_people_may_have_is_not_replaced_and_its_checksum_fits_it(self):
        # Two builds of one commit do not give the same bytes.
        first = self.app_files(b"the build of the first run")
        checksum = self.APP + ".sha256"
        for attached, sent in ((first, []), ({self.APP: first[self.APP]}, [checksum]),
                               ({**first, checksum: self.app_files()[checksum]}, [checksum])):
            with self.subTest(sent=sent), tempfile.TemporaryDirectory() as tmp:
                r, got, folder = self.publish_apps(tmp, attached)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(got, sent)
                self.assertEqual(folder[checksum], first[checksum])

    def test_an_app_that_was_damaged_on_the_way_is_not_sent(self):
        with tempfile.TemporaryDirectory() as tmp:
            r, sent, _ = self.publish_apps(tmp, {}, damage=True)
        self.assertNotEqual(r.returncode, 0)
        self.assertEqual(sent, [])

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
        self.assertIn("Install or update Ara Server on the rig with apt: https://github.com/open-astro/"
                      "openastro-ara/blob/v1.0.0-beta.1/docs/DEPLOY.md#quick-start\n", notes)
        self.assertNotIn(".deb", notes)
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
