"""Deterministic unit and integration tests for prebuilt Chromium SDK tooling."""

from __future__ import annotations

import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest


REPO = Path(__file__).resolve().parents[1]
SCRIPTS = REPO / "scripts"
sys.path.insert(0, str(SCRIPTS))

import macos_sdk  # noqa: E402
import sdk_manifest  # noqa: E402

PACKAGE_SDK_SCRIPT = SCRIPTS / "package-sdk.sh"
FETCH_SDK_SCRIPT = SCRIPTS / "fetch-sdk.sh"
BUILD_CLIENT_SCRIPT = SCRIPTS / "build-client.sh"
CHROMIUM_VERSION = "159.0.8154.113"


def _tool_env() -> dict[str, str]:
    return macos_sdk.build_sdk_env(macos_sdk.resolve_macos_sdk())


def _write_synthetic_repo(repo: Path, *, is_official_build: bool = False) -> None:
    (repo / "config").mkdir(parents=True, exist_ok=True)
    (repo / "scripts").mkdir(parents=True, exist_ok=True)
    (repo / "sdk/include").mkdir(parents=True, exist_ok=True)
    (repo / "sdk/chromium").mkdir(parents=True, exist_ok=True)
    (repo / "sdk/macos").mkdir(parents=True, exist_ok=True)
    (repo / "client/macos").mkdir(parents=True, exist_ok=True)
    (repo / f"patches/chromium/{CHROMIUM_VERSION}").mkdir(parents=True, exist_ok=True)

    (repo / "LICENSE").write_text("Apache License 2.0\n", encoding="utf-8")
    (repo / "config/chromium-versions.json").write_text(
        json.dumps(
            {
                "schemaVersion": 1,
                "architecture": "arm64",
                "versions": {
                    CHROMIUM_VERSION: {
                        "milestone": 159,
                        "tag": CHROMIUM_VERSION,
                        "commit": "d5259508ce2741a8a95a777bc5322901f84ffbf2",
                        "sourceArchiveSha256": "0" * 64,
                    }
                },
                "default": CHROMIUM_VERSION,
            },
            indent=2,
        )
        + "\n",
        encoding="utf-8",
    )
    (repo / "config/chromium-build.json").write_text(
        json.dumps({"schemaVersion": 1, "gnOutput": "out/Riarc"}, indent=2) + "\n",
        encoding="utf-8",
    )
    official_val = "true" if is_official_build else "false"
    (repo / "config/args.gn").write_text(
        f'target_cpu = "arm64"\nis_official_build = {official_val}\ngenerate_about_credits = true\n',
        encoding="utf-8",
    )
    (repo / "sdk/include/riarc.h").write_text("#pragma once\nint ri_engine_run(void);\n", encoding="utf-8")
    (repo / "sdk/chromium/ri_engine.cc").write_text("// stub\n", encoding="utf-8")
    (repo / "sdk/macos/RIBrowser.mm").write_text("// macos stub\n", encoding="utf-8")
    (repo / "client/macos/RiArcMain.swift").write_text(
        "@main struct Main { static func main() {} }\n", encoding="utf-8"
    )
    (repo / f"patches/chromium/{CHROMIUM_VERSION}/0001-stub.patch").write_text(
        "--- a/foo\n+++ b/foo\n", encoding="utf-8"
    )

    for script_name in ("sdk_manifest.py", "package-sdk.sh", "fetch-sdk.sh", "build-client.sh", "macos_sdk.py"):
        dst = repo / "scripts" / script_name
        shutil.copy2(SCRIPTS / script_name, dst)
        dst.chmod(0o755)


def _write_synthetic_chromium_src(src_dir: Path) -> None:
    (src_dir / "third_party/ffmpeg").mkdir(parents=True, exist_ok=True)
    (src_dir / "LICENSE").write_text("BSD-3-Clause Chromium Authors\n", encoding="utf-8")
    (src_dir / "third_party/ffmpeg/COPYING.LGPLv2.1").write_text("LGPL v2.1\n", encoding="utf-8")


def _build_stub_chromium_app(
    root: Path,
    *,
    version: str = CHROMIUM_VERSION,
    install_name: str | None = None,
    with_debug_info: bool = True,
) -> Path:
    root.mkdir(parents=True, exist_ok=True)
    env = _tool_env()
    src_main = root / "chromium_main.c"
    src_main.write_text("int main(void) { return 0; }\n", encoding="utf-8")
    src_fw = root / "chromium_fw.c"
    src_fw.write_text(
        "static int internal_helper(void) { return 42; }\n"
        "int ri_engine_run(void) { return internal_helper(); }\n",
        encoding="utf-8",
    )

    cflags = ["-g"] if with_debug_info else []
    exe_bin = root / "Chromium_exe"
    fw_bin = root / "Chromium_fw"
    subprocess.run(["xcrun", "clang", *cflags, str(src_main), "-o", str(exe_bin)], check=True, env=env)

    resolved_install_name = install_name or (
        f"@executable_path/../Frameworks/Chromium Framework.framework/Versions/{version}/Chromium Framework"
    )
    subprocess.run(
        [
            "xcrun",
            "clang",
            *cflags,
            "-dynamiclib",
            "-install_name",
            resolved_install_name,
            str(src_fw),
            "-o",
            str(fw_bin),
        ],
        check=True,
        env=env,
    )

    app = root / "Chromium.app"
    (app / "Contents/MacOS").mkdir(parents=True)
    (app / "Contents/Resources").mkdir(parents=True)
    shutil.copy2(exe_bin, app / "Contents/MacOS/Chromium")
    with (app / "Contents/Info.plist").open("wb") as handle:
        plistlib.dump(
            {
                "CFBundleExecutable": "Chromium",
                "CFBundleIdentifier": "org.chromium.Chromium",
                "CFBundleName": "Chromium",
                "CFBundleDisplayName": "Chromium",
                "CFBundleShortVersionString": version,
                "LSMinimumSystemVersion": "13.0",
            },
            handle,
        )

    fw_root = app / "Contents/Frameworks/Chromium Framework.framework"
    fw_ver = fw_root / "Versions" / version
    (fw_ver / "Resources").mkdir(parents=True)
    shutil.copy2(fw_bin, fw_ver / "Chromium Framework")
    with (fw_ver / "Resources/Info.plist").open("wb") as handle:
        plistlib.dump(
            {
                "CFBundleExecutable": "Chromium Framework",
                "CFBundleIdentifier": "org.chromium.Chromium.framework",
                "CFBundleShortVersionString": version,
            },
            handle,
        )
    (fw_root / "Versions/Current").symlink_to(version)
    (fw_root / "Chromium Framework").symlink_to("Versions/Current/Chromium Framework")
    (fw_root / "Resources").symlink_to("Versions/Current/Resources")
    return app


def _count_oso(binary: Path) -> int:
    proc = subprocess.run(["nm", "-a", str(binary)], capture_output=True, text=True, check=False)
    return sum(1 for line in proc.stdout.splitlines() if " OSO " in line)


class SDKManifestTests(unittest.TestCase):
    def test_digest_tracks_only_sdk_inputs_and_reports_exact_drift(self):
        with tempfile.TemporaryDirectory(prefix="riarc-sdk-digest-") as temp_dir:
            repo = Path(temp_dir) / "repo"
            _write_synthetic_repo(repo)

            base = sdk_manifest.compute_sdk_identity(repo)
            manifest = sdk_manifest.build_manifest(repo)
            self.assertEqual(manifest["sdkDigest"], base.sdk_digest)
            self.assertEqual(manifest["isOfficialBuild"], False)

            # Client and macOS wrapper changes must not invalidate the SDK digest.
            (repo / "client/macos/RiArcMain.swift").write_text("// changed client\n", encoding="utf-8")
            (repo / "sdk/macos/RIBrowser.mm").write_text("// changed wrapper\n", encoding="utf-8")
            after_client = sdk_manifest.compute_sdk_identity(repo)
            self.assertEqual(after_client.sdk_digest, base.sdk_digest)

            # Changing sdk/include/riarc.h must change only riarcHeaderSha256 and sdkDigest.
            (repo / "sdk/include/riarc.h").write_text("#pragma once\nint ri_engine_run(int);\n", encoding="utf-8")
            after_header = sdk_manifest.compute_sdk_identity(repo)
            self.assertNotEqual(after_header.sdk_digest, base.sdk_digest)
            self.assertNotEqual(after_header.inputs["riarcHeaderSha256"], base.inputs["riarcHeaderSha256"])
            self.assertEqual(after_header.inputs["sdkChromiumSha256"], base.inputs["sdkChromiumSha256"])
            self.assertEqual(after_header.inputs["patchesSha256"], base.inputs["patchesSha256"])
            self.assertEqual(after_header.inputs["engineConfigSha256"], base.inputs["engineConfigSha256"])

            errors = sdk_manifest.compare_manifest_to_identity(manifest, after_header)
            self.assertTrue(any("sdk/include/riarc.h" in err for err in errors))

            # Unfilled archive metadata fails when require_archive=True.
            archive_errors = sdk_manifest.compare_manifest_to_identity(manifest, base, require_archive=True)
            self.assertTrue(any("archive.sha256" in err for err in archive_errors))

    def test_rejects_is_official_build_true(self):
        with tempfile.TemporaryDirectory(prefix="riarc-sdk-official-") as temp_dir:
            repo = Path(temp_dir) / "repo"
            _write_synthetic_repo(repo, is_official_build=True)
            with self.assertRaises(sdk_manifest.SDKManifestError) as ctx:
                sdk_manifest.build_manifest(repo)
            self.assertIn("--riarc-client", str(ctx.exception))
            self.assertIn("make smoke", str(ctx.exception))

    def test_url_template_expansion(self):
        with tempfile.TemporaryDirectory(prefix="riarc-sdk-url-") as temp_dir:
            repo = Path(temp_dir) / "repo"
            _write_synthetic_repo(repo)
            manifest = sdk_manifest.build_manifest(repo)
            url = sdk_manifest.expand_url_template(manifest["archive"]["urlTemplate"], manifest)
            self.assertIn(manifest["archive"]["releaseTag"], url)
            self.assertIn(manifest["archive"]["filename"], url)
            self.assertTrue(url.startswith("https://"))

    def test_committed_repo_manifest_matches_current_inputs(self):
        manifest_path = REPO / "config/sdk-manifest.json"
        self.assertTrue(manifest_path.is_file(), "config/sdk-manifest.json must be committed")
        data = json.loads(manifest_path.read_text(encoding="utf-8"))
        self.assertEqual(data["archive"]["format"], "tar.gz")
        self.assertTrue(data["archive"]["filename"].endswith(".tar.gz"))
        self.assertEqual(data["isOfficialBuild"], False)
        proc = subprocess.run(
            [sys.executable, str(SCRIPTS / "sdk_manifest.py"), "verify", "--manifest", str(manifest_path)],
            capture_output=True,
            text=True,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)


class ArchiveDeterminismAndSafetyTests(unittest.TestCase):
    def test_archive_is_deterministic_across_mtimes_and_preserves_symlinks(self):
        with tempfile.TemporaryDirectory(prefix="riarc-sdk-det-") as temp_dir:
            root = Path(temp_dir)
            bundle = root / "Chromium.app"
            (bundle / "Versions/1.0").mkdir(parents=True)
            file_a = bundle / "Versions/1.0/bin"
            file_a.write_bytes(b"hello-world")
            os.chmod(file_a, 0o755)
            (bundle / "Versions/Current").symlink_to("1.0")

            formats = ["tar.gz"]
            if shutil.which("zstd"):
                formats.append("tar.zst")

            for fmt in formats:
                out1 = root / f"sdk1.{fmt}"
                out2 = root / f"sdk2.{fmt}"
                sha1, size1 = sdk_manifest.create_deterministic_archive(bundle, out1, fmt=fmt, compression_level=3)
                os.utime(file_a, (1700000000, 1700000000))
                sha2, size2 = sdk_manifest.create_deterministic_archive(bundle, out2, fmt=fmt, compression_level=3)
                self.assertEqual(sha1, sha2, f"Archive {fmt} must be deterministic across mtimes")
                self.assertEqual(size1, size2)

                extract_dir = root / f"extract-{fmt}"
                sdk_manifest.safe_extract_archive(out1, extract_dir, fmt=fmt)
                self.assertTrue((extract_dir / "Chromium.app/Versions/Current").is_symlink())
                self.assertEqual(os.readlink(extract_dir / "Chromium.app/Versions/Current"), "1.0")
                self.assertEqual((extract_dir / "Chromium.app/Versions/1.0/bin").read_bytes(), b"hello-world")
                self.assertTrue((extract_dir / "Chromium.app/Versions/1.0/bin").stat().st_mode & 0o111)

    def test_extract_rejects_traversal_and_escaping_symlinks(self):
        cases = [
            ("abs_path", "/etc/evil", tarfile.REGTYPE, ""),
            ("parent_escape", "Chromium.app/../../escape", tarfile.REGTYPE, ""),
            ("abs_symlink", "Chromium.app/badlink", tarfile.SYMTYPE, "/etc/passwd"),
            ("rel_escape_symlink", "Chromium.app/badlink", tarfile.SYMTYPE, "../../escape"),
        ]
        with tempfile.TemporaryDirectory(prefix="riarc-sdk-unsafe-") as temp_dir:
            root = Path(temp_dir)
            for label, name, kind, linkname in cases:
                archive = root / f"{label}.tar.gz"
                with tarfile.open(archive, "w:gz") as tf:
                    info = tarfile.TarInfo(name=name)
                    info.type = kind
                    if kind == tarfile.REGTYPE:
                        payload = b"bad"
                        info.size = len(payload)
                        tf.addfile(info, io.BytesIO(payload))
                    else:
                        info.linkname = linkname
                        tf.addfile(info)
                with self.assertRaises(sdk_manifest.SDKManifestError, msg=f"case {label} should be rejected"):
                    sdk_manifest.safe_extract_archive(archive, root / f"dest-{label}", fmt="tar.gz")


class PackageFetchAndDiscoveryTests(unittest.TestCase):
    def test_package_strips_oso_preserves_source_bundles_notices_and_fetch_installs(self):
        with tempfile.TemporaryDirectory(prefix="riarc-sdk-e2e-") as temp_dir:
            root = Path(temp_dir)
            repo = root / "repo"
            _write_synthetic_repo(repo)
            chromium_src = root / "chromium-src"
            _write_synthetic_chromium_src(chromium_src)
            engine_app = _build_stub_chromium_app(root / "src_engine", with_debug_info=True)
            fw_src = engine_app / f"Contents/Frameworks/Chromium Framework.framework/Versions/{CHROMIUM_VERSION}/Chromium Framework"
            src_oso_before = _count_oso(fw_src)
            src_mtime_before = fw_src.stat().st_mtime_ns
            self.assertGreater(src_oso_before, 0, "Synthetic framework should contain N_OSO entries before stripping")

            # Dry-run writes nothing to --output-dir or config/sdk-manifest.json.
            dry_out = root / "dry-dist"
            dry_proc = subprocess.run(
                [
                    "bash",
                    str(repo / "scripts/package-sdk.sh"),
                    "--engine",
                    str(engine_app),
                    "--chromium-src",
                    str(chromium_src),
                    "--output-dir",
                    str(dry_out),
                    "--format",
                    "tar.gz",
                    "--write-config",
                    "--dry-run",
                ],
                capture_output=True,
                text=True,
                env=_tool_env(),
            )
            self.assertEqual(dry_proc.returncode, 0, dry_proc.stderr)
            self.assertIn("[dry-run] SDK package verification succeeded.", dry_proc.stdout)
            self.assertFalse(dry_out.exists())
            self.assertFalse((repo / "config/sdk-manifest.json").exists())

            # Real package into dist/ without touching the source engine bundle.
            dist_dir = root / "dist"
            pkg_proc = subprocess.run(
                [
                    "bash",
                    str(repo / "scripts/package-sdk.sh"),
                    "--engine",
                    str(engine_app),
                    "--chromium-src",
                    str(chromium_src),
                    "--output-dir",
                    str(dist_dir),
                    "--write-config",
                ],
                capture_output=True,
                text=True,
                env=_tool_env(),
            )
            self.assertEqual(pkg_proc.returncode, 0, pkg_proc.stderr)
            self.assertEqual(_count_oso(fw_src), src_oso_before)
            self.assertEqual(fw_src.stat().st_mtime_ns, src_mtime_before)

            manifest_path = dist_dir / "sdk-manifest.json"
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
            self.assertEqual(manifest["archive"]["format"], "tar.gz")
            self.assertTrue(manifest["archive"]["filename"].endswith(".tar.gz"))
            archive_path = dist_dir / manifest["archive"]["filename"]
            sha_file = dist_dir / f"{manifest['archive']['filename']}.sha256"
            self.assertTrue(archive_path.is_file())
            self.assertTrue(sha_file.is_file())
            self.assertEqual(
                sha_file.read_text(encoding="utf-8").strip(),
                f"{manifest['archive']['sha256']}  {archive_path.name}",
            )
            self.assertEqual(manifest["build"]["symbolsStripped"], True)
            self.assertEqual(manifest["build"]["localOsoRemoved"], True)
            self.assertEqual(
                manifest["archive"]["urlTemplate"],
                "https://github.com/alikia2x/riarc/releases/download/{releaseTag}/{filename}",
            )

            # Install via fetch-sdk.sh using file:// URL and isolated cache dir.
            cache_dir = root / "cache"
            install_app = repo / "build/Chromium.app"
            fetch_proc = subprocess.run(
                [
                    "bash",
                    str(repo / "scripts/fetch-sdk.sh"),
                    "--manifest",
                    str(manifest_path),
                    "--url",
                    archive_path.as_uri(),
                    "--cache-dir",
                    str(cache_dir),
                    "--output",
                    str(install_app),
                ],
                capture_output=True,
                text=True,
                env=_tool_env(),
            )
            self.assertEqual(fetch_proc.returncode, 0, fetch_proc.stderr)
            installed_fw = install_app / f"Contents/Frameworks/Chromium Framework.framework/Versions/{CHROMIUM_VERSION}/Chromium Framework"
            self.assertTrue(installed_fw.is_file())
            self.assertEqual(_count_oso(installed_fw), 0)
            self.assertTrue((install_app / "Contents/Resources/THIRD_PARTY_LICENSES/RIARC-LICENSE").is_file())
            self.assertTrue((install_app / "Contents/Resources/THIRD_PARTY_LICENSES/CHROMIUM-LICENSE").is_file())
            self.assertTrue((install_app / "Contents/Resources/THIRD_PARTY_LICENSES/FFMPEG-COPYING.LGPLv2.1").is_file())

            # Exported _ri_engine_run must survive stripping.
            nm_proc = subprocess.run(["nm", "-gU", str(installed_fw)], capture_output=True, text=True, check=True)
            self.assertIn("_ri_engine_run", nm_proc.stdout)

            # Second fetch-sdk invocation is an idempotent no-op.
            fetch_again = subprocess.run(
                [
                    "bash",
                    str(repo / "scripts/fetch-sdk.sh"),
                    "--manifest",
                    str(manifest_path),
                    "--offline",
                    "--cache-dir",
                    str(cache_dir),
                    "--output",
                    str(install_app),
                ],
                capture_output=True,
                text=True,
                env=_tool_env(),
            )
            self.assertEqual(fetch_again.returncode, 0, fetch_again.stderr)
            self.assertIn("Up to date:", fetch_again.stdout)

            # --verify-only succeeds cleanly.
            verify_ok = subprocess.run(
                [
                    "bash",
                    str(repo / "scripts/fetch-sdk.sh"),
                    "--manifest",
                    str(manifest_path),
                    "--verify-only",
                    "--output",
                    str(install_app),
                ],
                capture_output=True,
                text=True,
                env=_tool_env(),
            )
            self.assertEqual(verify_ok.returncode, 0, verify_ok.stderr)

            # build-client.sh --app-only discovers build/Chromium.app automatically.
            clean_env = _tool_env()
            for key in ("RIARC_FRAMEWORK_DIR", "RIARC_ENGINE_OUT", "RIARC_CHROMIUM_APP", "RIARC_SKIP_SDK_COMPAT_CHECK"):
                clean_env.pop(key, None)
            build_app = subprocess.run(
                ["bash", str(repo / "scripts/build-client.sh"), "--app-only"],
                capture_output=True,
                text=True,
                env=clean_env,
            )
            self.assertEqual(build_app.returncode, 0, build_app.stderr)
            self.assertTrue((repo / "build/RiArc").is_file())

            # Mutating sdk/include/riarc.h triggers loud mismatch failure in build-client.sh.
            (repo / "sdk/include/riarc.h").write_text("#pragma once\nint ri_engine_run(int);\n", encoding="utf-8")
            mismatch = subprocess.run(
                ["bash", str(repo / "scripts/build-client.sh"), "--app-only"],
                capture_output=True,
                text=True,
                env=clean_env,
            )
            self.assertNotEqual(mismatch.returncode, 0)
            self.assertIn("sdk/include/riarc.h", mismatch.stderr)
            self.assertIn("make fetch-sdk", mismatch.stderr)

            # Explicit bypass allows temporary local iteration.
            bypass = subprocess.run(
                ["bash", str(repo / "scripts/build-client.sh"), "--app-only"],
                capture_output=True,
                text=True,
                env={**clean_env, "RIARC_SKIP_SDK_COMPAT_CHECK": "1"},
            )
            self.assertEqual(bypass.returncode, 0, bypass.stderr)

    def test_package_rejects_disallowed_absolute_link_path_and_version_mismatch(self):
        with tempfile.TemporaryDirectory(prefix="riarc-sdk-badlink-") as temp_dir:
            root = Path(temp_dir)
            repo = root / "repo"
            _write_synthetic_repo(repo)
            bad_app = _build_stub_chromium_app(
                root / "bad_link",
                install_name="/opt/homebrew/lib/Chromium Framework",
            )
            proc = subprocess.run(
                [
                    "bash",
                    str(repo / "scripts/package-sdk.sh"),
                    "--engine",
                    str(bad_app),
                    "--format",
                    "tar.gz",
                    "--dry-run",
                ],
                capture_output=True,
                text=True,
                env=_tool_env(),
            )
            self.assertNotEqual(proc.returncode, 0)
            self.assertIn("/opt/homebrew/lib/Chromium Framework", proc.stderr)

            wrong_ver_app = _build_stub_chromium_app(root / "wrong_ver", version="155.0.8059.84")
            proc_ver = subprocess.run(
                [
                    "bash",
                    str(repo / "scripts/package-sdk.sh"),
                    "--engine",
                    str(wrong_ver_app),
                    "--format",
                    "tar.gz",
                    "--dry-run",
                ],
                capture_output=True,
                text=True,
                env=_tool_env(),
            )
            self.assertNotEqual(proc_ver.returncode, 0)
            self.assertIn("version mismatch", proc_ver.stderr.lower())

    def test_fetch_rejects_bad_sha256_insecure_http_offline_miss_and_unfilled_manifest(self):
        with tempfile.TemporaryDirectory(prefix="riarc-sdk-fetch-err-") as temp_dir:
            root = Path(temp_dir)
            repo = root / "repo"
            _write_synthetic_repo(repo)
            empty_manifest = repo / "config/sdk-manifest.json"
            empty_data = sdk_manifest.build_manifest(repo, archive_format="tar.gz")
            empty_manifest.write_text(json.dumps(empty_data, indent=2) + "\n", encoding="utf-8")

            # Unfilled archive.sha256 fails loudly.
            unfilled = subprocess.run(
                ["bash", str(repo / "scripts/fetch-sdk.sh"), "--manifest", str(empty_manifest)],
                capture_output=True,
                text=True,
                env=_tool_env(),
            )
            self.assertNotEqual(unfilled.returncode, 0)
            self.assertIn("SHA-256", unfilled.stderr)

            # Corrupt archive fails SHA-256 verification and leaves no partial file behind.
            corrupt = root / "corrupt.tar.gz"
            corrupt.write_bytes(b"not-the-right-archive")
            filled = dict(empty_data)
            filled["archive"] = dict(empty_data["archive"])
            filled["archive"]["sha256"] = hashlib.sha256(b"expected-different-bytes").hexdigest()
            filled["archive"]["sizeBytes"] = 24
            filled_path = root / "filled.json"
            filled_path.write_text(json.dumps(filled, indent=2) + "\n", encoding="utf-8")

            bad_sha = subprocess.run(
                [
                    "bash",
                    str(repo / "scripts/fetch-sdk.sh"),
                    "--manifest",
                    str(filled_path),
                    "--archive",
                    str(corrupt),
                    "--output",
                    str(repo / "build/Chromium.app"),
                ],
                capture_output=True,
                text=True,
                env=_tool_env(),
            )
            self.assertNotEqual(bad_sha.returncode, 0)
            self.assertIn("SHA-256 verification failed", bad_sha.stderr)
            self.assertFalse((repo / "build/Chromium.app").exists())

            # --offline fails when archive is not cached.
            offline_miss = subprocess.run(
                [
                    "bash",
                    str(repo / "scripts/fetch-sdk.sh"),
                    "--manifest",
                    str(filled_path),
                    "--offline",
                    "--cache-dir",
                    str(root / "empty-cache"),
                    "--output",
                    str(repo / "build/Chromium.app"),
                ],
                capture_output=True,
                text=True,
                env=_tool_env(),
            )
            self.assertNotEqual(offline_miss.returncode, 0)
            self.assertIn("--offline", offline_miss.stderr)

            # Plain http:// URL rejected without --allow-insecure-http.
            insecure = subprocess.run(
                [
                    "bash",
                    str(repo / "scripts/fetch-sdk.sh"),
                    "--manifest",
                    str(filled_path),
                    "--url",
                    "http://example.invalid/sdk.tar.gz",
                    "--cache-dir",
                    str(root / "empty-cache"),
                    "--output",
                    str(repo / "build/Chromium.app"),
                ],
                capture_output=True,
                text=True,
                env=_tool_env(),
            )
            self.assertNotEqual(insecure.returncode, 0)
            self.assertIn("insecure http://", insecure.stderr)

    def test_build_client_discovers_riarc_chromium_app_and_errors_cleanly_when_missing(self):
        with tempfile.TemporaryDirectory(prefix="riarc-sdk-disc-") as temp_dir:
            root = Path(temp_dir)
            repo = root / "repo"
            _write_synthetic_repo(repo)
            external_app = _build_stub_chromium_app(root / "external")

            clean_env = _tool_env()
            for key in ("RIARC_FRAMEWORK_DIR", "RIARC_ENGINE_OUT", "RIARC_CHROMIUM_APP"):
                clean_env.pop(key, None)

            missing = subprocess.run(
                ["bash", str(repo / "scripts/build-client.sh"), "--app-only"],
                capture_output=True,
                text=True,
                env=clean_env,
            )
            self.assertNotEqual(missing.returncode, 0)
            self.assertIn("make fetch-sdk", missing.stderr)

            bad_env = subprocess.run(
                ["bash", str(repo / "scripts/build-client.sh"), "--app-only"],
                capture_output=True,
                text=True,
                env={**clean_env, "RIARC_CHROMIUM_APP": str(root / "does-not-exist.app")},
            )
            self.assertNotEqual(bad_env.returncode, 0)
            self.assertIn("does-not-exist.app", bad_env.stderr)

            ok = subprocess.run(
                ["bash", str(repo / "scripts/build-client.sh"), "--app-only"],
                capture_output=True,
                text=True,
                env={**clean_env, "RIARC_CHROMIUM_APP": str(external_app)},
            )
            self.assertEqual(ok.returncode, 0, ok.stderr)
            self.assertTrue((repo / "build/RiArc").is_file())


if __name__ == "__main__":
    unittest.main()
