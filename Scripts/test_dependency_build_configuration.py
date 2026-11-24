"""Non-build checks for dependency warnings and read-only submodule validation."""

import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
DCMTK_SCRIPT = ROOT / "Horos/Scripts/DCMTK/CMake.sh"
DCMTK_MAKE_SCRIPT = ROOT / "Horos/Scripts/DCMTK/Make.sh"
GDCM_SCRIPT = ROOT / "Horos/Scripts/GDCM/CMake.sh"
OPENSSL_SCRIPT = ROOT / "Horos/Scripts/OpenSSL/Config.sh"


def submodule_phase():
    project = subprocess.check_output([
        "plutil", "-convert", "xml1", "-o", "-", str(ROOT / "Horos.xcodeproj/project.pbxproj"),
    ])
    objects = plistlib.loads(project)["objects"]
    phase = next(item for item in objects.values()
                 if item.get("isa") == "PBXShellScriptBuildPhase" and item.get("name") == "Submodules")
    script = phase["shellScript"]
    return "\n".join(script) if isinstance(script, list) else script


class DependencyBuildConfigurationTests(unittest.TestCase):
    def test_dcmtk_uses_upstream_readdir_without_suppressing_deprecation_warnings(self):
        script = DCMTK_SCRIPT.read_text()
        self.assertIn("args+=(-DHAVE_READDIR_R:BOOL=OFF)", script)
        self.assertNotIn("-Wno-deprecated-declarations", script)
        detector = (ROOT / "DCMTK/CMake/CheckFunctionWithHeaderExists.cmake").read_text()
        self.assertIn('if(NOT DEFINED "${VARIABLE}")', detector)
        template = (ROOT / "DCMTK/CMake/osconfig.h.in").read_text()
        self.assertIn("#cmakedefine HAVE_READDIR_R", template)
        for filename in ("offilsys.cc", "ofstd.cc"):
            source = (ROOT / "DCMTK/ofstd/libsrc" / filename).read_text()
            self.assertIn("#if defined(HAVE_READDIR_R) && !defined(READDIR_IS_THREADSAFE)", source)
            self.assertIn("::readdir(" if filename == "offilsys.cc" else "readdir(dirPtr)", source)

    def test_upstream_xml_needs_no_warning_suppression(self):
        self.assertNotIn("-Wno-nontrivial-memcall", DCMTK_SCRIPT.read_text())
        self.assertNotIn("-Wno-nontrivial-memcall", (ROOT / "Horos.xcodeproj/project.pbxproj").read_text())
        subprocess.run(["git", "-C", str(ROOT / "DCMTK"), "diff", "--exit-code", "HEAD", "--"],
                       check=True, capture_output=True)

    def test_shell_syntax_without_running_dependency_configuration(self):
        for script in (DCMTK_SCRIPT, DCMTK_MAKE_SCRIPT, GDCM_SCRIPT, OPENSSL_SCRIPT):
            with self.subTest(script=script):
                subprocess.run(["/bin/bash", "-n", str(script)], check=True, capture_output=True)
        subprocess.run(["/bin/sh", "-n"], input=submodule_phase(), text=True, check=True, capture_output=True)

    def test_dependencies_reject_local_source_patches_before_reusing_configuration(self):
        for name, path in (("DCMTK", DCMTK_SCRIPT), ("GDCM", GDCM_SCRIPT), ("OpenSSL", OPENSSL_SCRIPT)):
            with self.subTest(dependency=name):
                script = path.read_text()
                guard = 'if ! git -C "$source_dir" diff --quiet HEAD --; then'
                self.assertIn(guard, script)
                self.assertLess(script.index(guard), script.index('mkdir -p "$cmake_dir"'))
                self.assertIn(f"{name} has local source changes.", script)

    def test_updated_dependency_sources_match_pristine_releases(self):
        for name, tag in (("GDCM", "v3.2.11"), ("OpenSSL", "openssl-4.1.0")):
            with self.subTest(dependency=name):
                checkout = ROOT / name
                head = subprocess.check_output(["git", "-C", str(checkout), "rev-parse", "HEAD"])
                release = subprocess.check_output(["git", "-C", str(checkout), "rev-parse", tag + "^{commit}"])
                self.assertEqual(head, release)
                subprocess.run(["git", "-C", str(checkout), "diff", "--exit-code", "HEAD", "--"],
                               check=True, capture_output=True)

    def test_openssl_uses_current_configuration_options(self):
        script = OPENSSL_SCRIPT.read_text()
        self.assertIn("configure_args+=( --debug )", script)
        self.assertIn('"darwin64-$arch-cc" no-shared no-tests', script)
        self.assertNotIn("debug-darwin64-", script)
        self.assertNotIn("no-engine", script)

    def test_dcmtk_cache_tracks_openssl_revision(self):
        script = DCMTK_SCRIPT.read_text()
        self.assertIn('openssl_revision="$(git -C "$PROJECT_DIR/OpenSSL" rev-parse HEAD)"', script)
        self.assertIn(' OpenSSL=$openssl_revision ', script)

    def test_app_links_dcmtk_from_products_not_temporary_install(self):
        project = subprocess.check_output([
            "plutil", "-convert", "xml1", "-o", "-", str(ROOT / "Horos.xcodeproj/project.pbxproj"),
        ])
        objects = plistlib.loads(project)["objects"]
        target = next(item for item in objects.values()
                      if item.get("isa") == "PBXNativeTarget" and item.get("name") == "Horos")
        configurations = objects[target["buildConfigurationList"]]["buildConfigurations"]
        for configuration in configurations:
            settings = objects[configuration]["buildSettings"]
            paths = settings["LIBRARY_SEARCH_PATHS"]
            self.assertIn("$(BUILT_PRODUCTS_DIR)/DCMTK/lib", paths)
            self.assertIn("$(CONFIGURATION_BUILD_DIR)/DCMTK/lib", paths)
            self.assertFalse(any("DCMTK.build/Install/lib" in path for path in paths))

    def reuse_dcmtk_products(self, *, missing=None, reconfigured=False, source_changed=False, incomplete=False):
        # Exercise only the reuse condition, not the dependency build script.
        script = DCMTK_MAKE_SCRIPT.read_text()
        marker = 'if [ "${dcmtk_source_changed}" = NO ]'
        gate = marker + script.split(marker, 1)[1].split("; then", 1)[0]
        probe = gate + '; then printf reuse; else printf rebuild; fi'
        with tempfile.TemporaryDirectory(prefix="horos-dcmtk-cache-") as directory:
            root = Path(directory)
            cmake = root / "CMake"
            install = root / "Install"
            products = root / "Products/DCMTK"
            for path in (cmake, install / "lib", products / "lib", products / "include"):
                if str(path.relative_to(root)) != missing:
                    path.mkdir(parents=True, exist_ok=True)
            buildhash = cmake / ".buildhash"
            make_stamp = root / "Make.stamp"
            if missing != "buildhash":
                buildhash.touch()
                os.utime(buildhash, (300 if reconfigured else 100, 300 if reconfigured else 100))
            if missing != "make_stamp":
                make_stamp.touch()
                os.utime(make_stamp, (200, 200))
            if incomplete:
                (products / ".incomplete").touch()
            env = dict(os.environ, dcmtk_source_changed="YES" if source_changed else "NO",
                       cmake_dir=str(cmake), install_dir=str(install), make_stamp=str(make_stamp),
                       copy_dir=str(products), copy_lib_dir=str(products / "lib"), copy_include_dir=str(products / "include"))
            result = subprocess.run(["/bin/sh", "-c", probe], env=env, capture_output=True, text=True, check=True)
            return result.stdout

    def test_current_complete_dcmtk_products_can_be_reused(self):
        self.assertEqual(self.reuse_dcmtk_products(), "reuse")

    def test_dcmtk_reconfiguration_requires_building_current_configuration(self):
        self.assertEqual(self.reuse_dcmtk_products(reconfigured=True), "rebuild")

    def test_missing_install_or_product_paths_cannot_reuse_dcmtk_products(self):
        for missing in ("Install/lib", "Products/DCMTK/lib", "Products/DCMTK/include", "buildhash", "make_stamp"):
            with self.subTest(missing=missing):
                self.assertEqual(self.reuse_dcmtk_products(missing=missing), "rebuild")

    def test_changed_sources_or_incomplete_dcmtk_products_are_not_reused(self):
        self.assertEqual(self.reuse_dcmtk_products(source_changed=True), "rebuild")
        self.assertEqual(self.reuse_dcmtk_products(incomplete=True), "rebuild")

    def run_phase_fixture(self, status="", exit_code=0):
        # Only a fake git command runs. No real submodules, configuration or builds
        # are invoked, and the phase's stamp stays inside this temporary fixture.
        with tempfile.TemporaryDirectory(prefix="horos-submodule-check-") as directory:
            root = Path(directory)
            project = root / "project with spaces"
            project.mkdir()
            derived = root / "derived files"
            git = root / "git"
            git.write_text('''#!/bin/sh
if [ "$1" != "-C" ] || [ "$2" != "$PROJECT_DIR" ] || [ "$3" != "submodule" ] || [ "$4" != "status" ] || [ "$5" != "--recursive" ] || [ "$#" != "5" ]; then
    echo "unexpected git command" >&2
    exit 97
fi
if [ "$FIXTURE_EXIT" != "0" ]; then
    echo "error: fixture git failure" >&2
    exit "$FIXTURE_EXIT"
fi
printf '%s\\n' "$FIXTURE_STATUS"
''')
            git.chmod(0o755)
            env = dict(os.environ, PATH=str(root) + os.pathsep + os.environ["PATH"],
                       PROJECT_DIR=str(project), DERIVED_FILE_DIR=str(derived),
                       FIXTURE_STATUS=status, FIXTURE_EXIT=str(exit_code))
            result = subprocess.run(["/bin/sh", "-c", submodule_phase()], env=env, capture_output=True, text=True)
            return result, (derived / "Submodules.stamp").exists()

    def test_initialized_submodules_are_read_only_and_create_stamp(self):
        result, stamped = self.run_phase_fixture(" abc123 DCMTK (DCMTK-3.7.1)\n abc456 OpenSSL (openssl-4.1.0)")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(stamped)
        script = submodule_phase()
        self.assertNotIn("git submodule sync", script)
        self.assertNotIn("config.lock", script)
        self.assertNotIn("rm ", script)

    def test_checked_out_revisions_are_not_reset(self):
        result, stamped = self.run_phase_fixture("+abc123 DCMTK (local-revision)")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(stamped)

    def test_git_errors_fail_the_phase_without_success_stamp(self):
        result, stamped = self.run_phase_fixture(exit_code=128)
        self.assertEqual(result.returncode, 128)
        self.assertIn("fixture git failure", result.stderr)
        self.assertFalse(stamped)
        self.assertNotIn("Using currently", result.stdout)

    def test_missing_or_conflicted_submodules_fail_without_stamp(self):
        for prefix in ("-", "U"):
            with self.subTest(prefix=prefix):
                result, stamped = self.run_phase_fixture(" abc456 OpenSSL (tag)\n" + prefix + "abc123 DCMTK")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("error: Dependency submodules are missing or conflicted", result.stderr)
                self.assertFalse(stamped)


if __name__ == "__main__":
    unittest.main()
