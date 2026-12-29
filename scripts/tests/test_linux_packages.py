"""The Linux app's packages (#1203): what packaging/client/build.sh hands to nfpm
and puts in the tarball, and that the AUR recipe asks for the same packages.

nfpm itself runs in CI only, where each package is installed on its own distro
(scripts/linux-smoke.sh). Here a fake one keeps the config it was given.
"""

import importlib.util
import os
import re
import shutil
import subprocess
import tarfile
import tempfile
import unittest
from pathlib import Path

import yaml

REPO_ROOT = Path(__file__).resolve().parents[2]
CLIENT = REPO_ROOT / "packaging" / "client"

spec = importlib.util.spec_from_file_location("linux_runtime_packages", REPO_ROOT / "scripts" / "linux-runtime-packages.py")
runtime = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runtime)
TABLE = runtime.RUNNING.read_text()

FORMATS = {"deb": "debian", "rpm": "fedora", "archlinux": "arch"}
# Writes down its config, and what stood in the folders the config names.
NFPM = """#!/bin/sh
while [ $# -gt 0 ]; do case "$1" in
  --config) config="$2"; shift;; --packager) kind="$2"; shift;; --target) target="$2"; shift;; esac; shift; done
cp "$config" "$TOLD/$kind.yaml"
echo "$APP_VERSION $APP_ARCH" >"$TOLD/$kind.env"
(cd "$APP_FILES" && find . -type f) | sort >"$TOLD/$kind.files"
echo "$target" >>"$TOLD/targets"
"""


class BuildTest(unittest.TestCase):
    def build(self, version="1.0.0~beta2", app=b"\0release\0", checksum_fails=False, already_there=()):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        # A copy of the repository's part that the script reads, with a VERSION of its own.
        for name in ("packaging/client", "scripts", "docs", "client/openastroara_client"):
            (root / "repo" / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(CLIENT, root / "repo/packaging/client")
        (root / "repo/scripts").mkdir()
        for script in ("linux-runtime-packages.py", "check-linux-smoke.py", "version.py"):
            shutil.copy(REPO_ROOT / "scripts" / script, root / "repo/scripts")
        (root / "repo/docs").mkdir()
        (root / "repo/client/openastroara_client").mkdir()
        for name in ("docs/RUNNING.md", "NOTICE.md", "3rd-party-licenses.txt", "client/openastroara_client/LICENSE"):
            shutil.copy(REPO_ROOT / name, root / "repo" / name)
        (root / "repo/VERSION").write_text(version + "\n")

        bundle = root / "bundle"
        for name in ("openastroara", "lib/libapp.so", "data/icudtl.dat", "new-in-flutter/x", "share/applications/a.desktop", "share/icons/i.png"):
            (bundle / name).parent.mkdir(parents=True, exist_ok=True)
            (bundle / name).write_bytes(app)
        (bundle / "openastroara").chmod(0o775)

        (root / "out").mkdir()
        for name in already_there:
            (root / "out" / name).write_text("old")

        (root / "bin").mkdir()
        (root / "told").mkdir()
        (root / "nfpm").write_text(NFPM)
        (root / "nfpm").chmod(0o755)
        with tarfile.open(root / "nfpm.tar.gz", "w:gz") as tar:
            tar.add(root / "nfpm", "nfpm")
        commands = {
            "curl": 'while [ "$1" != -o ]; do shift; done; cp "$NFPM_TAR" "$2"',
            "uname": "echo x86_64",
            # The real one would turn the fake nfpm down.
            "sha256sum": 'case "$1" in -c) cat >"$TOLD/checksum"; exit "$CHECKSUM";; esac; echo "sum $*"',
        }
        for name, does in commands.items():
            (root / "bin" / name).write_text(f"#!/bin/sh\n{does}\n")
            (root / "bin" / name).chmod(0o755)
        run = subprocess.run(
            ["bash", str(root / "repo/packaging/client/build.sh"), str(bundle), str(root / "out")],
            env={**os.environ, "PATH": f"{root / 'bin'}:{os.environ['PATH']}", "TOLD": str(root / "told")}
            | {"NFPM_TAR": str(root / "nfpm.tar.gz"), "CHECKSUM": str(int(checksum_fails))}
            | {"COPYFILE_DISABLE": "1"},  # a Mac's tar adds files of its own
            capture_output=True,
            text=True,
        )
        return run, root

    def test_each_format_asks_for_the_packages_of_its_own_column(self):
        run, root = self.build()
        self.assertEqual(run.returncode, 0, run.stderr)
        for kind, family in FORMATS.items():
            with self.subTest(kind=kind):
                config = yaml.safe_load((root / "told" / f"{kind}.yaml").read_text())
                self.assertEqual(config["depends"], runtime.packages(TABLE, family))
                self.assertEqual(config["recommends"], runtime.packages(TABLE, family, optional=True))

    def test_a_beta_is_written_as_each_package_manager_sorts_it(self):
        _, root = self.build("1.0.0~beta2")
        said = {kind: (root / "told" / f"{kind}.env").read_text().split() for kind in FORMATS}
        self.assertEqual(said, {"deb": ["1.0.0~beta2", "amd64"], "rpm": ["1.0.0~beta2", "amd64"], "archlinux": ["1.0.0beta2", "amd64"]})
        # GitHub changes a ~ in the name of a file.
        self.assertEqual([p.name for p in (root / "out").glob("*.tar.gz")], ["openastroara-client-1.0.0-beta.2-linux-x86_64.tar.gz"])

    def test_the_tarball_is_the_whole_bundle_with_its_licences_in_one_folder(self):
        _, root = self.build()
        top = "openastroara-client-1.0.0-beta.2-linux-x86_64"
        with tarfile.open(root / "out" / f"{top}.tar.gz") as tar:
            files = {m.name: m for m in tar.getmembers() if m.isfile()}
        docs = "share/doc/openastroara-client"
        self.assertEqual(
            set(files),
            {f"{top}/{f}" for f in ("openastroara", "lib/libapp.so", "data/icudtl.dat", "new-in-flutter/x", "share/applications/a.desktop", "share/icons/i.png")}
            | {f"{top}/{docs}/{f}" for f in ("LICENSE", "NOTICE.md", "3rd-party-licenses.txt", "copyright")},
        )
        self.assertEqual({(m.uid, m.gid) for m in files.values()}, {(0, 0)})
        self.assertEqual(files[f"{top}/openastroara"].mode, 0o755)

    def test_the_packages_hold_what_the_tarball_holds(self):
        _, root = self.build()
        with tarfile.open(next((root / "out").glob("*.tar.gz"))) as tar:
            want = sorted("./" + m.name.split("/", 1)[1] for m in tar.getmembers() if m.isfile())
        for kind in FORMATS:
            # share/ stands beside the app: it goes to /usr/share.
            got = [f.replace("./app/", "./", 1) for f in (root / "told" / f"{kind}.files").read_text().split()]
            self.assertEqual(sorted(got), want)

    def test_the_packages_of_an_earlier_version_go_and_other_files_stay(self):
        ours = ("openastroara-client_1.0.0~beta1_amd64.deb", "openastroara-client-1.0.0~beta1-1.x86_64.rpm")
        ours += ("openastroara-client-1.0.0beta1-1-x86_64.pkg.tar.zst", "openastroara-client-1.0.0-beta.1-linux-x86_64.tar.gz")
        others = ("openastroara-server_1.0.0~beta1_arm64.deb", "openastroara-client-notes.txt")
        run, root = self.build("1.0.0~beta2", already_there=ours + others)
        self.assertEqual(run.returncode, 0, run.stderr)
        self.assertEqual(
            {p.name for p in (root / "out").iterdir()},
            {"openastroara-client-1.0.0-beta.2-linux-x86_64.tar.gz", *others},
        )

    def test_the_checksums_are_those_of_its_own_files(self):
        others = ("openastroara-server_1.0.0~beta1_arm64.deb", "notes")
        run, _ = self.build(already_there=others)
        said = next(line for line in run.stdout.splitlines() if line.startswith("sum "))
        self.assertIn("openastroara-client-1.0.0-beta.2-linux-x86_64.tar.gz", said)
        for other in others:
            self.assertNotIn(other, said)

    def test_the_smoke_build_is_never_packed(self):
        run, root = self.build(app=b"\0--smoke-planning\0")
        self.assertNotEqual(run.returncode, 0)
        self.assertIn("--smoke-planning", run.stdout)
        self.assertEqual(list((root / "told").iterdir()), [])

    def test_an_nfpm_that_is_not_the_pinned_one_never_runs(self):
        run, root = self.build(checksum_fails=True)
        self.assertNotEqual(run.returncode, 0)
        self.assertRegex((root / "told/checksum").read_text(), r"^[0-9a-f]{64}  \S+\n$")
        self.assertEqual([p.name for p in (root / "told").iterdir()], ["checksum"])


class BundleTest(unittest.TestCase):
    """packaging/client/check-bundle.sh, with a readelf and an objdump that do as told."""

    def check(self, needs="libc.so.6", glibc="2.39", files=("openastroara", "lib/libdartjni.so")):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name in files:
                (root / "bundle" / name).parent.mkdir(parents=True, exist_ok=True)
                (root / "bundle" / name).write_bytes(b"\x7fELF")
                (root / "bundle" / name).chmod(0o755)
            (root / "bundle" / "notes.txt").write_text("text")
            (root / "bin").mkdir()
            for name, says in (("readelf", f"NEEDED [{needs}]"), ("objdump", f"(GLIBC_2.2.5) a\n(GLIBC_{glibc}) b")):
                (root / "bin" / name).write_text(f"#!/bin/sh\necho '{says}'\n")
                (root / "bin" / name).chmod(0o755)
            run = subprocess.run(["bash", str(CLIENT / "check-bundle.sh"), str(root / "bundle")],
                                 env={**os.environ, "PATH": f"{root / 'bin'}:{os.environ['PATH']}"}, capture_output=True, text=True)
            return run, {str(p.relative_to(root / "bundle")) for p in (root / "bundle").rglob("*") if p.is_file()}

    def test_a_good_bundle_passes_and_loses_only_the_java_library(self):
        run, left = self.check()
        self.assertEqual(run.returncode, 0, run.stdout + run.stderr)
        self.assertEqual(left, {"openastroara", "notes.txt"})

    def test_a_bundle_that_other_computers_cannot_start_fails(self):
        for told, says in (({"needs": "libjvm.so"}, "needs libjvm.so"), ({"glibc": "2.40"}, "needs GLIBC_2.40, above 2.39"),
                           ({"files": ()}, "no program in")):
            with self.subTest(**told):
                if "files" in told:
                    told = {"files": ("lib/libdartjni.so",)}  # only the one that is deleted
                run, _ = self.check(**told)
                self.assertEqual(run.returncode, 1, run.stdout + run.stderr)
                self.assertIn(says, run.stdout)


class InstallPageTest(unittest.TestCase):
    def test_the_install_page_names_what_the_app_needs_on_each_distro(self):
        page = (REPO_ROOT / "docs" / "INSTALL_APP.md").read_text()
        for family, command in (("debian", "apt install"), ("fedora", "dnf install"), ("arch", "pacman -S --needed")):
            with self.subTest(family=family):
                self.assertEqual(re.search(rf"^ *sudo {command} (.+)$", page, re.M)[1].split(), runtime.packages(TABLE, family))


class LayoutTest(unittest.TestCase):
    CONFIG = yaml.safe_load((CLIENT / "nfpm.yaml").read_text())

    def test_the_app_lies_where_the_server_package_has_nothing(self):
        server = REPO_ROOT / "packaging" / "debian"
        theirs = {"/" + str(p.relative_to(server)) for p in server.rglob("*")} - {"/usr", "/usr/share", "/usr/share/doc", "/opt"}
        ours = [c["dst"] for c in self.CONFIG["contents"]]
        self.assertIn("/opt/openastroara-client", ours)
        for path in ours:
            self.assertFalse(path in theirs or path.startswith("/opt/openastroara/"), path)

    def test_the_launcher_is_the_command_of_the_desktop_entry(self):
        linux = REPO_ROOT / "client/openastroara_client/linux"
        entry = next(linux.glob("*.desktop")).read_text()
        command = re.search(r"^Exec=(\S+)$", entry, re.M)[1]
        links = {c["dst"]: c["src"] for c in self.CONFIG["contents"] if c.get("type") == "symlink"}
        self.assertEqual(links, {f"/usr/bin/{command}": f"/opt/openastroara-client/{command}"})

    def test_the_recipe_says_the_same_of_the_app_as_the_packages(self):
        recipe = (CLIENT / "aur/PKGBUILD").read_text()
        for key, name in (("url", "homepage"), ("pkgdesc", "description")):
            self.assertIn(f"{key}='{self.CONFIG[name].splitlines()[0]}'\n", recipe)
        self.assertIn(f"license=('{self.CONFIG['license']}')\n", recipe)


class RecipeTest(unittest.TestCase):
    """packaging/client/aur/PKGBUILD, read by bash as makepkg reads it."""

    def ask(self, what, version=None):
        recipe = (CLIENT / "aur/PKGBUILD").read_text()
        if version:
            recipe = re.sub(r"^_version=.*$", f"_version={version}", recipe, flags=re.M)
        run = subprocess.run(["bash", "-c", f'set -eu\n{recipe}\nprintf "%s\\n" {what}'], capture_output=True, text=True, check=True)
        return run.stdout.splitlines()

    def test_the_recipe_asks_for_the_packages_of_the_arch_column(self):
        self.assertEqual(self.ask('"${depends[@]}"'), runtime.packages(TABLE, "arch"))
        self.assertEqual([o.split(":")[0] for o in self.ask('"${optdepends[@]}"')], runtime.packages(TABLE, "arch", optional=True))

    def test_the_recipe_takes_the_tarball_that_the_script_writes(self):
        self.assertEqual(
            self.ask('"$pkgver" "${source[@]}"', version="1.0.0-beta.2"),
            [
                "1.0.0beta2",
                "https://github.com/open-astro/openastro-ara/releases/download/v1.0.0-beta.2/openastroara-client-1.0.0-beta.2-linux-x86_64.tar.gz",
            ],
        )

    def test_the_recipe_puts_the_tarball_where_the_packages_put_it(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            top = root / self.ask('"$_folder"')[0]
            for name in ("openastroara", "lib/libapp.so", "share/applications/a.desktop"):
                (top / name).parent.mkdir(parents=True, exist_ok=True)
                (top / name).write_text("x")
            recipe = (CLIENT / "aur/PKGBUILD").read_text()
            subprocess.run(["bash", "-c", f"set -eu\n{recipe}\nsrcdir={root} pkgdir={root}/pkg\ncd {root}\npackage"], check=True)
            got = {str(p.relative_to(root / "pkg")) for p in (root / "pkg").rglob("*") if not p.is_dir()}
            app = "opt/openastroara-client"
            self.assertEqual(got, {"usr/bin/openastroara", f"{app}/openastroara", f"{app}/lib/libapp.so", "usr/share/applications/a.desktop"})
            self.assertEqual(os.readlink(root / "pkg/usr/bin/openastroara"), f"/{app}/openastroara")


if __name__ == "__main__":
    unittest.main()
