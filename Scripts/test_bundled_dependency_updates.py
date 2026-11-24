"""Read-only provenance and integration checks. Never compile or execute dependencies."""

import hashlib
import json
import re
import stat
import struct
import subprocess
import unittest
import zipfile

from test_macos_baseline import ROOT, project_objects


PROJECTS = ("Horos.xcodeproj/project.pbxproj",)
RETIRED = re.compile(r"JRSwizzle|jr_swizzle|KFSplitView|KBPopUpToolbarItem|"
                     r"KBDelayedPopUpButton|NSApplication-Dock|FeedbackReporter|Jasper|"
                     r"LetsMove|PFMove|MoveApplication\.strings|moveToApplicationsFolderAlertSuppress")


def sha256(data):
    return hashlib.sha256(data).hexdigest()


class BundledDependencyUpdateTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.objects = project_objects(PROJECTS[0])
        cls.horos = next(obj for obj in cls.objects.values()
                         if obj.get("isa") == "PBXNativeTarget" and obj.get("name") == "Horos")

    def build_files(self, phase_type):
        return [self.objects[file] for key in self.horos["buildPhases"]
                if self.objects[key]["isa"] == phase_type for file in self.objects[key]["files"]]

    def test_letsmove_sources_localizations_and_startup_are_removed(self):
        self.assertFalse((ROOT / "LetsMoveAndDock").exists())
        controller = (ROOT / "Horos/Sources/AppController.m").read_text()
        self.assertNotRegex(controller, RETIRED)
        for project in PROJECTS:
            self.assertNotRegex((ROOT / project).read_text(), RETIRED)

    def test_symlink_alias_helper_is_retained_unchanged_and_compiled_once(self):
        expected = {
            "NSString+SymlinksAndAliases.h": "610062ddd8ccf855d2a7ebcba94ff84adfb3a7954f77a14671c2b161025df811",
            "NSString+SymlinksAndAliases.m": "5a931aaabc8a9826d1c471200b65de9366300c7d3c8035c2d4b50a80e5a79db0",
        }
        for phase_type, name in (("PBXHeadersBuildPhase", "NSString+SymlinksAndAliases.h"),
                                 ("PBXSourcesBuildPhase", "NSString+SymlinksAndAliases.m")):
            path = f"Horos/Sources/{name}"
            with self.subTest(file=name):
                self.assertEqual(sha256((ROOT / path).read_bytes()), expected[name])
                references = [self.objects[obj["fileRef"]] for obj in self.build_files(phase_type)
                              if self.objects[obj["fileRef"]].get("path") == path]
                self.assertEqual(len(references), 1)
                self.assertEqual(references[0]["sourceTree"], "SOURCE_ROOT")
        for caller in ("AppController.m", "BrowserController.m", "BrowserController+Sources.m", "DicomDatabase.mm"):
            self.assertIn('#import "NSString+SymlinksAndAliases.h"',
                          (ROOT / "Horos/Sources" / caller).read_text())

    def test_validator_archive_and_license_match_the_recorded_upstream_bytes(self):
        root = ROOT / "Binaries"
        manifest = json.loads((root / "dciodvfy.UPSTREAM.json").read_text())
        self.assertEqual(manifest["version"], "1.00.snapshot.20260927113651")
        self.assertTrue(manifest["archive"].startswith("https://www.dclunie.com/"))
        archive = root / manifest["packaged_archive"]
        self.assertEqual(sha256(archive.read_bytes()), manifest["packaged_archive_sha256"])
        with zipfile.ZipFile(archive) as packaged:
            self.assertEqual(packaged.namelist(), [manifest["upstream_member"]])
            info = packaged.getinfo(manifest["upstream_member"])
            self.assertTrue((info.external_attr >> 16) & stat.S_IXUSR)
            data = packaged.read(info)
        self.assertEqual(sha256(data), manifest["binary_sha256"])
        self.assertIn(manifest["version"].encode(), data)
        license_info = manifest["license"]
        self.assertEqual(sha256((root / license_info["path"]).read_bytes()), license_info["sha256"])

    def test_validator_contains_native_arm64_and_intel_slices_with_only_system_libraries(self):
        with zipfile.ZipFile(ROOT / "Binaries/dciodvfy.zip") as packaged:
            data = packaged.read("dciodvfy")
        magic, count = struct.unpack_from(">II", data)
        self.assertEqual(magic, 0xCAFEBABE)
        self.assertEqual(count, 2)
        architectures = set()
        for index in range(count):
            cpu, _, offset, size, _ = struct.unpack_from(">IIIII", data, 8 + index * 20)
            architectures.add(cpu)
            self.assertLessEqual(offset + size, len(data))
            self.assertEqual(data[offset:offset + 4], b"\xcf\xfa\xed\xfe")
            command_count = struct.unpack_from("<I", data, offset + 16)[0]
            cursor = offset + 32
            dependencies = []
            for _ in range(command_count):
                command, length = struct.unpack_from("<II", data, cursor)
                self.assertGreaterEqual(length, 8)
                self.assertLessEqual(cursor + length, offset + size)
                if command in (0xC, 0x80000018, 0x8000001F, 0x20, 0x80000023):
                    name_offset = struct.unpack_from("<I", data, cursor + 8)[0]
                    dependencies.append(data[cursor + name_offset:cursor + length].split(b"\0")[0].decode())
                cursor += length
            self.assertEqual(set(dependencies), {"/usr/lib/libSystem.B.dylib", "/usr/lib/libc++.1.dylib"})
        self.assertEqual(architectures, {0x0100000C, 0x01000007})

    def test_validator_and_its_original_license_are_packaged_once(self):
        resources = [self.objects[obj["fileRef"]] for obj in self.build_files("PBXResourcesBuildPhase")]
        for name in ("dciodvfy", "dciodvfy.LICENSE.txt"):
            self.assertEqual(sum(obj.get("name", obj.get("path")) == name for obj in resources), 1)
        self.assertTrue((ROOT / "DICOMValidator/DICOMValidator.mm").is_file())
        action = (ROOT / "Horos/Sources/XMLController.m").read_text()
        self.assertIn('stringByAppendingPathComponent:@"/dciodvfy"', action)

    def test_validator_unpacking_cannot_keep_a_stale_newer_local_copy(self):
        script = ROOT / "Horos/Scripts/Horos/Unzip.sh"
        text = script.read_text()
        self.assertIn("set -eu", text)
        self.assertIn("unzip -oq dciodvfy.zip dciodvfy", text)
        self.assertNotIn("unzip -u", text)
        subprocess.run(["/bin/sh", "-n", str(script)], check=True, capture_output=True)
        phase = next(obj for obj in self.objects.values()
                     if obj.get("isa") == "PBXShellScriptBuildPhase" and obj.get("name") == "Unzip Binaries")
        self.assertIn("$(PROJECT_DIR)/Binaries/dciodvfy.zip", phase["inputPaths"])
        self.assertIn("$(PROJECT_DIR)/Horos/Scripts/Horos/Unzip.sh", phase["inputPaths"])
        self.assertIn("$(PROJECT_DIR)/Binaries/dciodvfy", phase["outputPaths"])

    def test_unused_dependency_files_and_references_are_removed(self):
        for name in ("Horos/Sources/JRSwizzle.h", "Horos/Sources/JRSwizzle.m",
                     "Horos/Sources/KFSplitView.h", "Horos/Sources/KFSplitView.m",
                     "Nitrogen/Sources/KBPopUpToolbarItem.h", "Nitrogen/Sources/KBPopUpToolbarItem.m",
                     "LetsMoveAndDock/NSApplication-Dock.h", "LetsMoveAndDock/NSApplication-Dock.m",
                     "Binaries/FeedbackReporter.framework.zip", "Binaries/Jasper"):
            self.assertFalse((ROOT / name).exists(), name)
        for project in PROJECTS:
            self.assertNotRegex((ROOT / project).read_text(), RETIRED)
        for directory in ("Horos", "Nitrogen", "Preference Panes"):
            for path in (ROOT / directory).rglob("*"):
                if path.is_file() and path.suffix in (".h", ".m", ".mm", ".c", ".cpp", ".swift", ".xib", ".storyboard"):
                    self.assertNotRegex(path.read_text(errors="replace"), RETIRED, str(path))

    def test_project_references_are_not_dangling(self):
        for project in PROJECTS:
            objects = project_objects(project)
            for key, obj in objects.items():
                for field in ("children", "files", "buildPhases", "buildConfigurations", "targets", "dependencies"):
                    for reference in obj.get(field, []):
                        self.assertIn(reference, objects, (project, key, field, reference))
                for field in ("fileRef", "target", "targetProxy", "buildConfigurationList"):
                    if field in obj:
                        self.assertIn(obj[field], objects, (project, key, field))


if __name__ == "__main__":
    unittest.main()
