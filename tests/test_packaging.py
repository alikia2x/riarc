"""Unit tests for RiArc release packaging update metadata and appcast generation."""

from __future__ import annotations

import base64
import hashlib
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET


REPO = Path(__file__).resolve().parents[1]
PACKAGE_SCRIPT = REPO / "scripts/package-app.sh"
APPCAST_SCRIPT = REPO / "scripts/generate-appcast.py"

sys.path.insert(0, str(REPO / "scripts"))
import macos_sdk  # noqa: E402


SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
RIARC_NS = "https://riarc.app/xml-namespaces/update"


def _build_stub_engine_app(root: Path, chromium_version: str = "155.0.8059.84") -> tuple[Path, Path]:
    """Create a minimal synthetic Chromium.app and client stub executable for packaging tests."""
    stub_src = root / "stub.c"
    stub_src.write_text("int main(void) { return 0; }\n", encoding="utf-8")
    stub_exe = root / "stub_exe"
    stub_lib_src = root / "stub_lib.c"
    stub_lib_src.write_text("int riarc_stub(void) { return 1; }\n", encoding="utf-8")
    stub_dylib = root / "libstub.dylib"

    tool_env = macos_sdk.build_sdk_env(macos_sdk.resolve_macos_sdk())
    subprocess.run(["xcrun", "clang", str(stub_src), "-o", str(stub_exe)], check=True, env=tool_env)
    subprocess.run(
        ["xcrun", "clang", "-dynamiclib", str(stub_lib_src), "-o", str(stub_dylib)],
        check=True,
        env=tool_env,
    )

    engine_app = root / "Chromium.app"
    (engine_app / "Contents/MacOS").mkdir(parents=True)
    (engine_app / "Contents/Resources/en.lproj").mkdir(parents=True)
    shutil.copy2(stub_exe, engine_app / "Contents/MacOS/Chromium")
    with (engine_app / "Contents/Info.plist").open("wb") as handle:
        plistlib.dump(
            {
                "CFBundleExecutable": "Chromium",
                "CFBundleIdentifier": "org.chromium.Chromium",
                "CFBundleName": "Chromium",
                "CFBundleDisplayName": "Chromium",
                "CFBundleShortVersionString": chromium_version,
                "CFBundleVersion": "8059.84",
                "KSProductID": "org.chromium.Chromium",
                "KSUpdateURL": "https://tools.google.com/service/update2",
                "KSChannelID": "stable",
                "KSChannelID-arm64": "stable-arm64",
                "SUFeedURL": "https://upstream.invalid/feed.xml",
                "SUPublicEDKey": "upstream-key-should-be-stripped",
            },
            handle,
        )

    fw_ver = engine_app / f"Contents/Frameworks/Chromium Framework.framework/Versions/{chromium_version}"
    (fw_ver / "Resources").mkdir(parents=True)
    (fw_ver / "Libraries").mkdir(parents=True)
    (fw_ver / "Helpers").mkdir(parents=True)
    shutil.copy2(stub_dylib, fw_ver / "Chromium Framework")
    shutil.copy2(stub_dylib, fw_ver / "Libraries/libstub.dylib")
    with (fw_ver / "Resources/Info.plist").open("wb") as handle:
        plistlib.dump(
            {
                "CFBundleExecutable": "Chromium Framework",
                "CFBundleIdentifier": "org.chromium.Chromium.framework",
                "CFBundleShortVersionString": chromium_version,
            },
            handle,
        )

    fw_root = engine_app / "Contents/Frameworks/Chromium Framework.framework"
    (fw_root / "Versions/Current").symlink_to(chromium_version)
    (fw_root / "Chromium Framework").symlink_to("Versions/Current/Chromium Framework")
    (fw_root / "Resources").symlink_to("Versions/Current/Resources")
    (fw_root / "Helpers").symlink_to("Versions/Current/Helpers")
    (fw_root / "Libraries").symlink_to("Versions/Current/Libraries")
    return engine_app, stub_exe


class PackagingUpdateMetadataTests(unittest.TestCase):
    def _base_env(self, stub_exe: Path) -> dict[str, str]:
        env = {
            **os.environ,
            "RIARC_CLIENT_EXECUTABLE": str(stub_exe),
            "RIARC_SIGN_MODE": "dev",
            "RIARC_LOCAL_CONFIG": "",
        }
        for key in (
            "RIARC_CODESIGN_IDENTITY",
            "RIARC_RELEASE",
            "RIARC_CODESIGN_KEYCHAIN",
            "RIARC_UPDATE_FEED_URL",
            "RIARC_UPDATE_PUBLIC_KEY",
            "RIARC_APP_VERSION",
            "RIARC_BUNDLE_VERSION",
        ):
            env.pop(key, None)
        return env

    def test_opt_in_update_metadata_and_version_overrides_strip_keystone(self):
        with tempfile.TemporaryDirectory(prefix="riarc-pkg-update-") as temp_dir:
            root = Path(temp_dir)
            engine_app, stub_exe = _build_stub_engine_app(root, "155.0.8059.84")
            output_app = root / "out/Riarc.app"
            ed_pub_b64 = base64.b64encode(bytes(range(32))).decode("ascii")
            feed_url = "https://updates.riarc.app/macos/appcast.xml"

            env = {
                **self._base_env(stub_exe),
                "RIARC_UPDATE_FEED_URL": feed_url,
                "RIARC_UPDATE_PUBLIC_KEY": ed_pub_b64,
                "RIARC_APP_VERSION": "1.2.3",
                "RIARC_BUNDLE_VERSION": "123",
            }
            proc = subprocess.run(
                [
                    "bash",
                    str(PACKAGE_SCRIPT),
                    "--engine",
                    str(engine_app),
                    "--output",
                    str(output_app),
                ],
                capture_output=True,
                text=True,
                env=env,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)

            plist = plistlib.loads((output_app / "Contents/Info.plist").read_bytes())
            self.assertEqual(plist["CFBundleShortVersionString"], "1.2.3")
            self.assertEqual(plist["CFBundleVersion"], "123")
            self.assertEqual(plist["LSMinimumSystemVersion"], "14.0")
            self.assertEqual(plist["RiArcChromiumVersion"], "155.0.8059.84")
            self.assertEqual(plist["SUFeedURL"], feed_url)
            self.assertEqual(plist["SUPublicEDKey"], ed_pub_b64)
            for ks_key in ("KSProductID", "KSUpdateURL", "KSChannelID", "KSChannelID-arm64"):
                self.assertNotIn(ks_key, plist)

            # Without opt-in update env vars, upstream SUFeedURL/SUPublicEDKey are stripped
            # while RiArcChromiumVersion is still recorded.
            output_default = root / "out/RiarcDefault.app"
            proc_default = subprocess.run(
                [
                    "bash",
                    str(PACKAGE_SCRIPT),
                    "--engine",
                    str(engine_app),
                    "--output",
                    str(output_default),
                ],
                capture_output=True,
                text=True,
                env=self._base_env(stub_exe),
            )
            self.assertEqual(proc_default.returncode, 0, proc_default.stderr)
            default_plist = plistlib.loads((output_default / "Contents/Info.plist").read_bytes())
            self.assertEqual(default_plist["RiArcChromiumVersion"], "155.0.8059.84")
            self.assertEqual(default_plist["CFBundleShortVersionString"], "155.0.8059.84")
            self.assertNotIn("SUFeedURL", default_plist)
            self.assertNotIn("SUPublicEDKey", default_plist)
            self.assertNotIn("KSUpdateURL", default_plist)

    def test_rejects_insecure_feed_url_and_invalid_public_key(self):
        with tempfile.TemporaryDirectory(prefix="riarc-pkg-invalid-") as temp_dir:
            root = Path(temp_dir)
            engine_app, stub_exe = _build_stub_engine_app(root)
            output_app = root / "out/Riarc.app"

            bad_url = subprocess.run(
                [
                    "bash",
                    str(PACKAGE_SCRIPT),
                    "--engine",
                    str(engine_app),
                    "--output",
                    str(output_app),
                    "--update-feed-url",
                    "http://updates.riarc.app/appcast.xml",
                ],
                capture_output=True,
                text=True,
                env=self._base_env(stub_exe),
            )
            self.assertNotEqual(bad_url.returncode, 0)
            self.assertIn("https://", bad_url.stderr)

            bad_key = subprocess.run(
                [
                    "bash",
                    str(PACKAGE_SCRIPT),
                    "--engine",
                    str(engine_app),
                    "--output",
                    str(output_app),
                    "--update-public-key",
                    base64.b64encode(b"too-short").decode("ascii"),
                ],
                capture_output=True,
                text=True,
                env=self._base_env(stub_exe),
            )
            self.assertNotEqual(bad_key.returncode, 0)
            self.assertIn("32-byte Ed25519", bad_key.stderr)


class GenerateAppcastTests(unittest.TestCase):
    def test_generates_signed_appcast_and_verifies_ed25519_and_sha256(self):
        with tempfile.TemporaryDirectory(prefix="riarc-appcast-") as temp_dir:
            root = Path(temp_dir)
            archive = root / "RiArc-1.2.0.zip"
            payload = b"PK\x03\x04riarc-release-archive-payload" * 64
            archive.write_bytes(payload)
            expected_sha256 = hashlib.sha256(payload).hexdigest()

            priv_pem = root / "ed25519-priv.pem"
            pub_pem = root / "ed25519-pub.pem"
            subprocess.run(
                ["openssl", "genpkey", "-algorithm", "ED25519", "-out", str(priv_pem)],
                check=True,
                capture_output=True,
            )
            subprocess.run(
                ["openssl", "pkey", "-in", str(priv_pem), "-pubout", "-out", str(pub_pem)],
                check=True,
                capture_output=True,
            )

            out_xml = root / "appcast.xml"
            proc = subprocess.run(
                [
                    sys.executable,
                    str(APPCAST_SCRIPT),
                    "--archive",
                    str(archive),
                    "--url",
                    "https://downloads.riarc.app/releases/RiArc-1.2.0.zip",
                    "--version",
                    "120",
                    "--short-version",
                    "1.2.0",
                    "--chromium-version",
                    "155.0.8059.84",
                    "--min-system-version",
                    "14.0",
                    "--release-notes",
                    "<ul><li>Chromium 155 security update</li></ul>",
                    "--pub-date",
                    "Thu, 24 Dec 2026 12:00:00 GMT",
                    "--ed-private-key",
                    str(priv_pem),
                    "--output",
                    str(out_xml),
                ],
                capture_output=True,
                text=True,
            )
            self.assertEqual(proc.returncode, 0, proc.stderr)

            tree = ET.parse(out_xml)
            rss = tree.getroot()
            self.assertEqual(rss.tag, "rss")
            self.assertEqual(rss.attrib["version"], "2.0")
            items = rss.findall("./channel/item")
            self.assertEqual(len(items), 1)

            item = items[0]
            self.assertEqual(item.findtext("title"), "Version 1.2.0")
            self.assertEqual(item.findtext("pubDate"), "Thu, 24 Dec 2026 12:00:00 GMT")
            self.assertEqual(item.findtext(f"{{{SPARKLE_NS}}}version"), "120")
            self.assertEqual(item.findtext(f"{{{SPARKLE_NS}}}shortVersionString"), "1.2.0")
            self.assertEqual(item.findtext(f"{{{SPARKLE_NS}}}minimumSystemVersion"), "14.0")
            self.assertIsNone(item.find(f"{{{SPARKLE_NS}}}channel"))
            self.assertEqual(item.findtext(f"{{{RIARC_NS}}}chromiumVersion"), "155.0.8059.84")
            self.assertIn("Chromium 155 security update", item.findtext("description") or "")

            enclosure = item.find("enclosure")
            self.assertIsNotNone(enclosure)
            assert enclosure is not None
            self.assertEqual(
                enclosure.attrib["url"],
                "https://downloads.riarc.app/releases/RiArc-1.2.0.zip",
            )
            self.assertEqual(enclosure.attrib["length"], str(len(payload)))
            self.assertEqual(enclosure.attrib[f"{{{SPARKLE_NS}}}sha256"], expected_sha256)

            ed_sig_b64 = enclosure.attrib[f"{{{SPARKLE_NS}}}edSignature"]
            sig_file = root / "sig.bin"
            sig_file.write_bytes(base64.b64decode(ed_sig_b64, validate=True))
            verify = subprocess.run(
                [
                    "openssl",
                    "pkeyutl",
                    "-verify",
                    "-pubin",
                    "-inkey",
                    str(pub_pem),
                    "-rawin",
                    "-in",
                    str(archive),
                    "-sigfile",
                    str(sig_file),
                ],
                capture_output=True,
                text=True,
            )
            self.assertEqual(verify.returncode, 0, verify.stderr)

            # Prepend a beta release into the existing appcast and verify ordering and channel tag.
            beta_archive = root / "RiArc-1.3.0-beta.1.zip"
            beta_archive.write_bytes(b"beta-payload")
            proc_beta = subprocess.run(
                [
                    sys.executable,
                    str(APPCAST_SCRIPT),
                    "--archive",
                    str(beta_archive),
                    "--url",
                    "https://downloads.riarc.app/beta/RiArc-1.3.0-beta.1.zip",
                    "--version",
                    "130",
                    "--short-version",
                    "1.3.0-beta.1",
                    "--chromium-version",
                    "156.0.8100.12",
                    "--channel",
                    "beta",
                    "--existing",
                    str(out_xml),
                    "--output",
                    str(out_xml),
                ],
                capture_output=True,
                text=True,
            )
            self.assertEqual(proc_beta.returncode, 0, proc_beta.stderr)

            updated_items = ET.parse(out_xml).getroot().findall("./channel/item")
            self.assertEqual(len(updated_items), 2)
            self.assertEqual(updated_items[0].findtext(f"{{{SPARKLE_NS}}}version"), "130")
            self.assertEqual(updated_items[0].findtext(f"{{{SPARKLE_NS}}}channel"), "beta")
            self.assertEqual(updated_items[1].findtext(f"{{{SPARKLE_NS}}}version"), "120")

    def test_rejects_insecure_download_url_and_bad_signature(self):
        with tempfile.TemporaryDirectory(prefix="riarc-appcast-bad-") as temp_dir:
            root = Path(temp_dir)
            archive = root / "RiArc.zip"
            archive.write_bytes(b"data")

            bad_url = subprocess.run(
                [
                    sys.executable,
                    str(APPCAST_SCRIPT),
                    "--archive",
                    str(archive),
                    "--url",
                    "http://downloads.riarc.app/RiArc.zip",
                    "--version",
                    "10",
                    "--short-version",
                    "1.0.0",
                    "--chromium-version",
                    "155.0.8059.84",
                ],
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(bad_url.returncode, 0)
            self.assertIn("https://", bad_url.stderr)

            bad_sig = subprocess.run(
                [
                    sys.executable,
                    str(APPCAST_SCRIPT),
                    "--archive",
                    str(archive),
                    "--url",
                    "https://downloads.riarc.app/RiArc.zip",
                    "--version",
                    "10",
                    "--short-version",
                    "1.0.0",
                    "--chromium-version",
                    "155.0.8059.84",
                    "--ed-signature",
                    base64.b64encode(b"short").decode("ascii"),
                ],
                capture_output=True,
                text=True,
            )
            self.assertNotEqual(bad_sig.returncode, 0)
            self.assertIn("64 bytes", bad_sig.stderr)


if __name__ == "__main__":
    unittest.main()
