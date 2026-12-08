#!/usr/bin/env python3
"""Unit tests for packaging tools. These fixtures are not iOS runtime tests."""
import io
import plistlib
import stat
import struct
import tempfile
import unittest
import warnings
import zipfile
from pathlib import Path
from rebrand import unpack, rebrand, logo, digest, NAME, DEVELOPER, BUNDLE_ID, launch_logo
from verify_rebrand import verify_png
from audit_ipa import signature_summary
from deep_inspect import dependencies

class PackagingTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.archive = self.root / "input.ipa"
        self.out = self.root / "expanded"

    def zip(self, entries):
        with zipfile.ZipFile(self.archive, "w") as z:
            for name, data in entries:
                z.writestr(name, data)

    def fixture(self, executable="Music"):
        info = {"CFBundleExecutable": executable, "CFBundleDisplayName":"MilYan",
                "CFBundleName":"MilYan", "CFBundleIdentifier":"org.example.music"}
        self.zip([("Payload/Music.app/Info.plist", plistlib.dumps(info)),
                  ("Payload/Music.app/Music", b"fixture executable"),
                  ("Payload/Music.app/AppIcon20x20@2x.png", logo(40,40)),
                  ("Payload/Music.app/Frameworks/libExample.dylib", b"fixture library"),
                  ("Payload/Music.app/_CodeSignature/CodeResources", b"old signature"),
                  ("Payload/Music.app/embedded.mobileprovision", b"old profile")])

    def test_rebrand_preserves_executable_and_library(self):
        self.fixture()
        input_hash = digest(self.archive)
        app = unpack(self.archive,self.out)
        exe_hash = digest(app/"Music")
        lib_hash = digest(app/"Frameworks/libExample.dylib")
        report = rebrand(app)
        info = plistlib.loads((app/"Info.plist").read_bytes())
        self.assertEqual(info["CFBundleDisplayName"],NAME)
        self.assertEqual(info["CustomBuildDeveloper"],DEVELOPER)
        self.assertEqual(info["CFBundleIdentifier"],BUNDLE_ID)
        self.assertEqual(report["original_bundle_identifier"],"org.example.music")
        self.assertEqual(digest(app/"Music"),exe_hash)
        self.assertEqual(digest(app/"Frameworks/libExample.dylib"),lib_hash)
        self.assertEqual(digest(self.archive),input_hash)
        self.assertFalse((app/"_CodeSignature").exists())
        self.assertFalse((app/"embedded.mobileprovision").exists())
        self.assertFalse(report["runtime_modified"])
        verify_png((app/"AppIcon20x20@2x.png").read_bytes(),40,40)

    def test_traversal_rejected(self):
        self.zip([("../outside",b"x")])
        with self.assertRaises(ValueError): unpack(self.archive,self.out)
        self.assertFalse((self.root/"outside").exists())

    def test_absolute_path_rejected(self):
        self.zip([("/outside",b"x")])
        with self.assertRaises(ValueError): unpack(self.archive,self.out)

    def test_symlink_rejected(self):
        item=zipfile.ZipInfo("Payload/link")
        item.create_system=3
        item.external_attr=(stat.S_IFLNK|0o777)<<16
        self.zip([(item,b"../../outside")])
        with self.assertRaises(ValueError): unpack(self.archive,self.out)

    def test_duplicate_rejected(self):
        with warnings.catch_warnings():
            warnings.simplefilter("ignore",UserWarning)
            self.zip([("Payload/same",b"a"),("Payload/same",b"b")])
        with self.assertRaises(ValueError): unpack(self.archive,self.out)

    def test_missing_app_rejected(self):
        self.zip([("Payload/file",b"x")])
        with self.assertRaises(ValueError): unpack(self.archive,self.out)

    def test_multiple_apps_rejected(self):
        self.zip([("Payload/A.app/file",b"a"),("Payload/B.app/file",b"b")])
        with self.assertRaises(ValueError): unpack(self.archive,self.out)

    def test_executable_path_rejected(self):
        self.fixture("../Music")
        app=unpack(self.archive,self.out)
        with self.assertRaisesRegex(ValueError,"Invalid CFBundleExecutable"): rebrand(app)

    def test_icon_crc_detects_damage(self):
        data=bytearray(logo(20,20))
        data[-1]^=1
        with self.assertRaises(ValueError): verify_png(bytes(data),20,20)

    def test_icon_dimensions_verified(self):
        with self.assertRaises(ValueError): verify_png(logo(20,20),21,20)

    def test_launch_image_dimensions(self):
        verify_png(launch_logo(120,240),120,240)

    def test_signature_audit_rejects_truncated_command(self):
        data = bytearray(32)
        data[:4] = b"\xcf\xfa\xed\xfe"
        struct.pack_into("<II", data, 16, 1, 8)
        data.extend(struct.pack("<II", 0x1d, 16))
        with self.assertRaisesRegex(ValueError, "Invalid load command size"):
            signature_summary(data)

    def test_signature_audit_rejects_truncated_blob(self):
        data = bytearray(32)
        data[:4] = b"\xcf\xfa\xed\xfe"
        struct.pack_into("<II", data, 16, 1, 16)
        data.extend(struct.pack("<IIII", 0x1d, 16, 48, 100))
        with self.assertRaisesRegex(ValueError, "Truncated signature"):
            signature_summary(data)

    def test_signature_audit_reports_no_identity_evidence(self):
        data = bytearray(32)
        data[:4] = b"\xcf\xfa\xed\xfe"
        report = signature_summary(data)
        self.assertFalse(report["signature_present"])
        self.assertFalse(report["cms_signature_present"])
        self.assertFalse(report["xml_entitlements_present"])

    def test_dependency_inspection_distinguishes_weak_load(self):
        name = b"@rpath/libExample.dylib\0"
        command = struct.pack("<IIIIII", 0x80000018, 24+len(name), 24, 0, 0, 0)+name
        data = bytearray(32)
        data[:4] = b"\xcf\xfa\xed\xfe"
        struct.pack_into("<I", data, 4, 0x100000c)
        struct.pack_into("<II", data, 16, 1, len(command))
        result = dependencies(data+command)
        self.assertEqual(result["dependencies"], [{"name": "@rpath/libExample.dylib", "kind": "weak"}])

    def test_dependency_inspection_rejects_wrong_architecture(self):
        data = bytearray(32)
        data[:4] = b"\xcf\xfa\xed\xfe"
        with self.assertRaisesRegex(ValueError, "Expected arm64"):
            dependencies(data)

    def test_dependency_inspection_rejects_invalid_string_offset(self):
        data = bytearray(32)
        data[:4] = b"\xcf\xfa\xed\xfe"
        struct.pack_into("<I", data, 4, 0x100000c)
        struct.pack_into("<II", data, 16, 1, 24)
        data.extend(struct.pack("<IIIIII", 0xc, 24, 100, 0, 0, 0))
        with self.assertRaisesRegex(ValueError, "Invalid dylib/rpath string offset"):
            dependencies(data)

    def test_logo_is_deterministic(self):
        self.assertEqual(logo(40,40),logo(40,40))

if __name__=="__main__":
    unittest.main(verbosity=2)
