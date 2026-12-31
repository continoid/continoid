"""Tests for scripts/continoid/release_tools.py. Run: python3 -m unittest discover -s scripts/continoid/tests

Set CONTINOID_UPDATE_FIXTURE=1 to rewrite scripts/continoid/testdata/feed-sample/{stable,beta}.json (read by the
Android and macOS tests). legacy-0.11-*.* there are the feeds as published for 0.11.0-rev.1 Beta 3; keep them.
"""

import base64
import contextlib
import datetime as dt
import io
import json
import os
import plistlib
import re
import struct
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import release_tools  # noqa: E402
import versions  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey  # noqa: E402

ROOT = Path(__file__).resolve().parents[3]
FIXTURE_DIR = Path(__file__).resolve().parents[1] / "testdata" / "feed-sample"
TEST_SEED = bytes(range(1, 33))


class MacArchiveTests(unittest.TestCase):
    def test_requires_only_the_selected_architecture_and_feed(self):
        names = (
            "MacOS/ContinoidMac", "Frameworks/libcontinoid_connect.dylib",
            "Frameworks/llama.framework/Versions/A/llama", "Frameworks/Sparkle.framework/Versions/B/Sparkle",
            "Helpers/continoid-browser-host", "PlugIns/ContinoidShare.appex/Contents/MacOS/ContinoidShare",
        )
        with tempfile.TemporaryDirectory() as tmp:
            for arch, cpu, other in (("arm64", 0x0100000C, 0x01000007), ("x86_64", 0x01000007, 0x0100000C)):
                archive = Path(tmp) / f"{arch}.zip"
                feed_url = "https://example.test/appcast" + ("-intel.xml" if arch == "x86_64" else ".xml")
                with zipfile.ZipFile(archive, "w") as z:
                    for name in names:
                        z.writestr("Continoid.app/Contents/" + name, struct.pack("<II", 0xFEEDFACF, cpu))
                    z.writestr("Continoid.app/Contents/Info.plist", plistlib.dumps({"SUFeedURL": feed_url, "SUPublicEDKey": "key"}))
                self.assertEqual(release_tools.verify_macos_archive(archive, "Continoid", arch, feed_url=feed_url, public_key="key"), len(names))
                with self.assertRaisesRegex(release_tools.ReleaseError, "signed Sparkle feed"):
                    release_tools.verify_macos_archive(archive, "Continoid", arch, feed_url=feed_url + "-wrong", public_key="key")
                with zipfile.ZipFile(archive, "a") as z:
                    z.writestr("Continoid.app/Contents/Helpers/wrong-arch", struct.pack("<II", 0xFEEDFACF, other))
                with self.assertRaisesRegex(release_tools.ReleaseError, f"only {arch} code"):
                    release_tools.verify_macos_archive(archive, "Continoid", arch)


class ReleaseFixture:
    def __init__(self, root: Path):
        self.root = root
        self.key_file = root / "test.key"
        self.key_file.write_text(base64.b64encode(TEST_SEED).decode())
        self.public = release_tools.public_key_b64(Ed25519PrivateKey.from_private_bytes(TEST_SEED))
        self.apk = root / "app-release.apk"
        self.apk.write_bytes(b"apk-bytes" * 100)
        self.dmg = root / "Continoid-macOS.dmg"
        self.dmg.write_bytes(b"dmg-bytes" * 100)
        self.zip = root / "Continoid-macOS.zip"
        self.zip.write_bytes(b"zip-bytes" * 100)
        self.intel_dmg = root / "Continoid-macOS-x86_64.dmg"
        self.intel_dmg.write_bytes(b"intel-dmg-bytes" * 100)
        self.intel_zip = root / "Continoid-macOS-x86_64.zip"
        self.intel_zip.write_bytes(b"intel-zip-bytes" * 100)
        self.notes = root / "notes.md"
        self.notes.write_text("Adds update channels.\nFixes <tags> & things.")

    def assemble(self, dist, channel, version, build, tag, previous=None, apk=True, mac=True, published="2026-10-25T13:15:00Z", intel=False):
        argv = [
            "assemble", "--channel", channel, "--version", version, "--build", str(build), "--tag", tag,
            "--dist", str(dist), "--notes-file", str(self.notes), "--published", published,
            "--ed-key", str(self.key_file), "--ed-public-key", self.public,
        ]
        if apk:
            argv += ["--apk", str(self.apk)]
        if mac:
            argv += ["--dmg", str(self.dmg), "--zip", str(self.zip)]
        if intel:
            argv += ["--intel-dmg", str(self.intel_dmg), "--intel-zip", str(self.intel_zip)]
        if previous:
            argv += ["--previous-channels", str(previous)]
        return release_tools.main(argv)


class VersionTests(unittest.TestCase):
    def test_build_number_is_monotonic_and_fits_version_code(self):
        moments = [
            dt.datetime(2026, 10, 25, 13, 15, tzinfo=dt.timezone.utc),
            dt.datetime(2026, 10, 25, 13, 16, tzinfo=dt.timezone.utc),
            dt.datetime(2026, 12, 31, 23, 59, tzinfo=dt.timezone.utc),
            dt.datetime(2027, 1, 1, 0, 0, tzinfo=dt.timezone.utc),
            dt.datetime(2099, 12, 31, 23, 59, tzinfo=dt.timezone.utc),
        ]
        numbers = [release_tools.build_number(m) for m in moments]
        self.assertEqual(numbers[0], 262981315)
        self.assertEqual(numbers, sorted(numbers))
        self.assertEqual(len(set(numbers)), len(numbers))
        self.assertLess(numbers[-1], 2_100_000_000)

    def test_build_number_uses_utc(self):
        ist = dt.timezone(dt.timedelta(hours=5, minutes=30))
        self.assertEqual(release_tools.build_number(dt.datetime(2026, 10, 25, 18, 45, tzinfo=ist)), 262981315)

    def test_versions_per_channel(self):
        now = dt.datetime(2026, 11, 16, 13, 15, tzinfo=dt.timezone.utc)
        self.assertEqual(release_tools.resolve_version("stable", "1.1.0", None, now), ("1.1.0", "v1.1.0"))
        self.assertEqual(release_tools.resolve_version("beta", "1.1.0", "1.1.0-beta.1", now), ("1.1.0-beta.1", "v1.1.0-beta.1"))
        for channel, requested in [("beta", None), ("beta", "1.1.0"), ("stable", "1.1.0-beta.1"),
                                   ("nightly", None), ("nightly", "1.1.0-nightly.20261116"), ("beta", "1.2.0-beta.1"), ("canary", None),
                                   # New releases never use the pre-1.0 form.
                                   ("beta", "1.1.0-rev.1-beta.1"), ("stable", "1.1.0-rev.1")]:
            with self.assertRaises(release_tools.ReleaseError, msg=f"{channel} {requested}"):
                release_tools.resolve_version(channel, "1.1.0", requested, now)
        with self.assertRaises(release_tools.ReleaseError):
            release_tools.resolve_version("beta", "0.11.0-rev.1", "0.11.0-rev.1-beta.4", now)

    def test_release_notes_check_rejects_old_headings_and_accepts_beta_core(self):
        notes = "# Continoid 1.0.7\n\n## What's new in 1.0.7\n\nUpgrading from 1.0.6 is supported."
        release_tools.check_release_notes(notes, "1.0.7")
        release_tools.check_release_notes(notes, "1.0.7-beta.1")
        for stale in (
            notes.replace("1.0.7", "1.0.6", 1),
            notes.replace("in 1.0.7", "in 1.0.6"),
            "# Continoid v1.0.6\n",
            "## What's new in 1.0.6:\n",
            "No version heading here.\n",
        ):
            with self.assertRaises(release_tools.ReleaseError):
                release_tools.check_release_notes(stale, "1.0.7")

    def test_version_command_prints_store_and_display_versions(self):
        out = io.StringIO()
        props = {**release_tools.load_properties(), "EDITION_NEXT_VERSION": "1.0.0"}
        with patch.object(release_tools, "load_properties", return_value=props), contextlib.redirect_stdout(out):
            self.assertEqual(release_tools.main(["version", "beta", "--version", "1.0.0-beta.3", "--now", "2026-11-16T12:00:00Z"]), 0)
        env = dict(line.split("=", 1) for line in out.getvalue().splitlines())
        self.assertEqual(env["VERSION_NAME"], "1.0.0-beta.3")
        self.assertEqual(env["BUILD_NUMBER"], "263201200")
        self.assertEqual(env["STORE_VERSION"], "1.0.0")
        self.assertEqual(env["DISPLAY_VERSION"], "'1.0 Beta 3'")


class CodeModelReleaseTests(unittest.TestCase):
    def setUp(self):
        self.props = release_tools.load_properties()
        self.manifest = json.loads((ROOT / "macos/Resources/otp-model.json").read_bytes())
        model = self.manifest["url"].rsplit("/", 1)[-1]
        self.release = {
            "draft": False,
            "prerelease": True,
            "assets": [
                {"name": model, "state": "uploaded", "size": self.manifest["size"],
                 "digest": "sha256:" + self.manifest["sha256"]},
                *[{"name": name, "state": "uploaded"} for name in (
                    "otp-model.json", "NOTICE", "GEMMA-TERMS-OF-USE.txt",
                    "GEMMA-PROHIBITED-USE-POLICY.txt", "CODE-MODEL-TERMS.txt")],
            ],
        }

    def test_published_model_matches_manifest(self):
        with patch.object(release_tools, "fetch", side_effect=[json.dumps(self.release), json.dumps(self.manifest)]):
            release_tools.verify_code_model(self.props)

    def test_disabled_model_download_fails_before_network_access(self):
        self.props["OTP_MODEL_MANIFEST_URL"] = ""
        with patch.object(release_tools, "fetch") as fetch, self.assertRaises(release_tools.ReleaseError):
            release_tools.verify_code_model(self.props)
        fetch.assert_not_called()

    def test_missing_release_fails(self):
        with patch.object(release_tools, "fetch", return_value=None), self.assertRaises(release_tools.ReleaseError):
            release_tools.verify_code_model(self.props)

    def test_remote_manifest_must_match_the_bundled_manifest(self):
        different_manifest = {**self.manifest, "version": 2}
        with patch.object(release_tools, "fetch", side_effect=[json.dumps(self.release), json.dumps(different_manifest)]):
            with self.assertRaisesRegex(release_tools.ReleaseError, "manifest"):
                release_tools.verify_code_model(self.props)

    def test_wrong_model_digest_fails(self):
        self.release["assets"][0]["digest"] = "sha256:" + "0" * 64
        with patch.object(release_tools, "fetch", side_effect=[json.dumps(self.release), json.dumps(self.manifest)]):
            with self.assertRaisesRegex(release_tools.ReleaseError, "SHA-256"):
                release_tools.verify_code_model(self.props)

    def test_missing_model_terms_fails(self):
        self.release["assets"].pop()
        with patch.object(release_tools, "fetch", side_effect=[json.dumps(self.release), json.dumps(self.manifest)]):
            with self.assertRaisesRegex(release_tools.ReleaseError, "CODE-MODEL-TERMS.txt"):
                release_tools.verify_code_model(self.props)


class AssembleTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.fixture = ReleaseFixture(self.root)
        self.props = release_tools.load_properties()

    def tearDown(self):
        self.temp.cleanup()

    def test_architectures_have_independent_signed_appcasts_and_merge(self):
        first = self.root / "first"
        self.assertEqual(self.fixture.assemble(first, "stable", "1.0.3", 263530100, "v1.0.3", intel=True), 0)
        channels = first / "channels"
        feed = json.loads((channels / "stable.json").read_text())
        arm_item, = release_tools.parse_appcast((channels / "appcast.xml").read_bytes())
        intel_item, = release_tools.parse_appcast((channels / "appcast-intel.xml").read_bytes())
        self.assertEqual(arm_item["url"], feed["macos"]["zip"]["url"])
        self.assertEqual(intel_item["url"], feed["macosIntel"]["zip"]["url"])
        self.assertNotEqual(arm_item["edSignature"], intel_item["edSignature"])
        self.assertTrue(intel_item["url"].endswith("-macOS-x86_64.zip"))
        release_tools.verify(first, self.props, self.fixture.public)

        second = self.root / "second"
        self.assertEqual(self.fixture.assemble(second, "beta", "1.0.4-beta.1", 263530200, "v1.0.4-beta.1", intel=True), 0)
        release_tools.rebase(second, channels, self.props)
        for name, suffix in (("appcast.xml", "-macOS.zip"), ("appcast-intel.xml", "-macOS-x86_64.zip")):
            items = release_tools.parse_appcast((second / "channels" / name).read_bytes())
            self.assertEqual(len(items), 2)
            self.assertTrue(all(item["url"].endswith(suffix) for item in items))
        release_tools.verify(second, self.props, self.fixture.public)
        # A swapped feed must be rejected even though the archives have valid signatures.
        (second / "channels" / "appcast-intel.xml").write_bytes((second / "channels" / "appcast.xml").read_bytes())
        with self.assertRaisesRegex(release_tools.ReleaseError, "wrong architecture"):
            release_tools.verify(second, self.props, self.fixture.public)

    def test_assemble_writes_valid_feed_sums_and_signed_appcast(self):
        dist = self.root / "dist"
        self.assertEqual(self.fixture.assemble(dist, "beta", "1.1.0-beta.1", 262981315, "v1.1.0-beta.1"), 0)
        feed = json.loads((dist / "channels" / "beta.json").read_text())
        self.assertEqual(feed["android"]["versionCode"], 262981315)
        self.assertTrue(feed["android"]["url"].endswith("/v1.1.0-beta.1/Continoid-1.1.0-beta.1-Android.apk"))
        self.assertEqual(feed["macos"]["zip"]["sha256"], release_tools.sha256_file(self.fixture.zip))
        sums = (dist / "release" / "SHA256SUMS").read_text().splitlines()
        # APK, DMG, ZIP, the macOS SBOM and the provenance file
        self.assertEqual(len(sums), 5)
        self.assertTrue(any(line.endswith("Continoid-1.1.0-beta.1-macOS.sbom.cdx.json") for line in sums))
        items = release_tools.parse_appcast((dist / "channels" / "appcast.xml").read_bytes())
        self.assertEqual([(i["channel"], i["version"]) for i in items], [("beta", "262981315")])
        self.assertIn("&lt;tags&gt;", items[0]["description"])
        report = release_tools.verify(dist, self.props, self.fixture.public)
        self.assertIn("SHA256SUMS ok", report)
        self.assertTrue(any("EdDSA ok" in line for line in report))

    def test_tampered_zip_fails_verification(self):
        dist = self.root / "dist"
        self.fixture.assemble(dist, "beta", "1.1.0-beta.1", 262981315, "v1.1.0-beta.1")
        (dist / "release" / "Continoid-1.1.0-beta.1-macOS.zip").write_bytes(b"evil")
        with self.assertRaises(release_tools.ReleaseError):
            release_tools.verify(dist, self.props, self.fixture.public)

    def test_adversarial_sha256sums_rejected(self):
        dist = self.root / "dist"
        self.fixture.assemble(dist, "beta", "1.1.0-beta.1", 262981315, "v1.1.0-beta.1")
        release_dir = dist / "release"
        sums_path = release_dir / "SHA256SUMS"
        original_lines = sums_path.read_text(encoding="utf-8").splitlines()
        original = sums_path.read_text(encoding="utf-8")
        first_digest, first_name = original_lines[0].split("  ", 1)
        outside = self.root / "outside.bin"
        outside.write_bytes(b"outside")
        outside_digest = release_tools.sha256_file(outside)
        cases = [
            ("malformed separator", f"{first_digest} {first_name}\n", "malformed SHA256SUMS"),
            ("invalid hex digest", f"{'g' * 64}  {first_name}\n" + "\n".join(original_lines[1:]) + "\n", "invalid digest"),
            ("uppercase digest", f"{first_digest.upper()}  {first_name}\n" + "\n".join(original_lines[1:]) + "\n", "invalid digest"),
            ("short digest", f"{first_digest[:-1]}  {first_name}\n" + "\n".join(original_lines[1:]) + "\n", "invalid digest"),
            ("dot entry", original + f"{first_digest}  .\n", "invalid or duplicate entry"),
            ("dotdot entry", original + f"{first_digest}  ..\n", "invalid or duplicate entry"),
            ("empty name", original + f"{first_digest}  \n", "invalid or duplicate entry"),
            ("path traversal", original + f"{outside_digest}  ../outside.bin\n", "invalid or duplicate entry"),
            ("subdirectory entry", original + f"{first_digest}  sub/{first_name}\n", "invalid or duplicate entry"),
            ("backslash entry", original + f"{first_digest}  sub\\{first_name}\n", "invalid or duplicate entry"),
            ("duplicate entry", original + original_lines[0] + "\n", "invalid or duplicate entry"),
            ("missing referenced file", original + f"{first_digest}  missing.bin\n", "missing or outside release directory"),
            ("missing entry for extra file", "\n".join(original_lines[1:]) + "\n", "missing entries"),
        ]
        for label, content, pattern in cases:
            with self.subTest(label=label):
                sums_path.write_text(content, encoding="utf-8")
                with self.assertRaisesRegex(release_tools.ReleaseError, pattern):
                    release_tools.verify(dist, self.props, self.fixture.public)
        # Symlink inside release/ pointing outside release_dir must be rejected.
        link_name = "escape.bin"
        (release_dir / link_name).symlink_to(outside)
        try:
            sums_path.write_text(original + f"{outside_digest}  {link_name}\n", encoding="utf-8")
            with self.assertRaisesRegex(release_tools.ReleaseError, "missing or outside release directory"):
                release_tools.verify(dist, self.props, self.fixture.public)
        finally:
            (release_dir / link_name).unlink()
        # Symlink inside release/ pointing to another file inside release/ must also be rejected.
        intra_link = release_dir / "alias.bin"
        intra_link.symlink_to(release_dir / first_name)
        try:
            sums_path.write_text(original + f"{first_digest}  alias.bin\n", encoding="utf-8")
            with self.assertRaisesRegex(release_tools.ReleaseError, "missing or outside release directory"):
                release_tools.verify(dist, self.props, self.fixture.public)
        finally:
            intra_link.unlink()
        # Extra unreferenced file (or broken symlink) is rejected even when existing entries match.
        sums_path.write_text(original, encoding="utf-8")
        broken = release_dir / "broken.bin"
        broken.symlink_to(release_dir / "does-not-exist")
        try:
            with self.assertRaisesRegex(release_tools.ReleaseError, "missing entries"):
                release_tools.verify(dist, self.props, self.fixture.public)
        finally:
            broken.unlink()
        extra = release_dir / "unlisted.bin"
        extra.write_bytes(b"sneaky")
        try:
            with self.assertRaisesRegex(release_tools.ReleaseError, "missing entries"):
                release_tools.verify(dist, self.props, self.fixture.public)
        finally:
            extra.unlink()

    def test_wrong_key_is_refused(self):
        dist = self.root / "dist"
        other = base64.b64encode(bytes(32)).decode()
        code = release_tools.main([
            "assemble", "--channel", "beta", "--version", "1.1.0-beta.1", "--build", "1", "--tag", "t",
            "--dist", str(dist), "--dmg", str(self.fixture.dmg), "--zip", str(self.fixture.zip),
            "--ed-key", str(self.fixture.key_file), "--ed-public-key", other,
        ])
        self.assertEqual(code, 1)

    def test_appcast_merges_channels_and_keeps_newest(self):
        previous = self.root / "published"
        previous.mkdir()
        (previous / "appcast.xml").write_bytes((FIXTURE_DIR / "legacy-0.11-appcast.xml").read_bytes())
        self.assertTrue(any(item["channel"] == "nightly" for item in release_tools.parse_appcast((previous / "appcast.xml").read_bytes())))
        builds = []
        for number in range(1, 8):
            dist = self.root / f"b{number}"
            build = 263200000 + number * 100
            builds.append(build)
            version = f"1.1.0-beta.{number}"
            self.assertEqual(self.fixture.assemble(dist, "beta", version, build, f"v{version}", previous=previous), 0)
            self.publish_feeds(dist, previous)
        dist = self.root / "stable"
        self.assertEqual(self.fixture.assemble(dist, "stable", "1.1.0", 263201000, "v1.1.0", previous=previous), 0)
        items = release_tools.parse_appcast((dist / "channels" / "appcast.xml").read_bytes())
        beta = [int(i["version"]) for i in items if i["channel"] == "beta"]
        self.assertEqual(beta, sorted(builds, reverse=True)[:5])
        self.assertNotIn("nightly", [i["channel"] for i in items])
        self.assertEqual(items[0]["channel"], "stable")
        self.assertNotIn("<sparkle:channel>stable", (dist / "channels" / "appcast.xml").read_text())

    def test_refuses_a_build_that_is_not_newer_than_published(self):
        published = self.root / "published"
        first = self.root / "first"
        self.fixture.assemble(first, "beta", "1.1.0-beta.2", 263000000, "v1.1.0-beta.2")
        published.mkdir()
        (published / "beta.json").write_bytes((first / "channels" / "beta.json").read_bytes())
        code = self.fixture.assemble(self.root / "second", "beta", "1.1.0-beta.3", 262000000, "v1.1.0-beta.3", previous=published)
        self.assertEqual(code, 1)

    def test_android_only_release_retires_nightly_appcast_entries(self):
        live = self.root / "live"
        live.mkdir()
        (live / "appcast.xml").write_bytes((FIXTURE_DIR / "legacy-0.11-appcast.xml").read_bytes())
        dist = self.root / "android-only"
        self.assertEqual(self.fixture.assemble(dist, "beta", "1.1.0-beta.1", 263201200,
                                               "v1.1.0-beta.1", previous=live, mac=False), 0)
        self.assertEqual(release_tools.main(["rebase", "--dist", str(dist), "--previous-channels", str(live)]), 0)
        items = release_tools.parse_appcast((dist / "channels" / "appcast.xml").read_bytes())
        self.assertTrue(items)
        self.assertNotIn("nightly", [i["channel"] for i in items])
        self.assertEqual(release_tools.main(["verify", "--dist", str(dist), "--ed-public-key", self.fixture.public]), 0)

    def publish_feeds(self, dist, published):
        published.mkdir(exist_ok=True)
        for name in ("beta.json", "stable.json", "appcast.xml"):
            if (dist / "channels" / name).is_file():
                (published / name).write_bytes((dist / "channels" / name).read_bytes())

    def test_rebase_keeps_items_published_meanwhile(self):
        # Two releases assemble from the same published feeds; the beta publishes first.
        start = self.root / "start"
        self.fixture.assemble(self.root / "s", "stable", "1.0.0", 262900000, "v1.0.0")
        self.publish_feeds(self.root / "s", start)
        beta = self.root / "beta"
        stable = self.root / "stable"
        self.fixture.assemble(beta, "beta", "1.1.0-beta.1", 262980000, "v1.1.0-beta.1", previous=start)
        self.fixture.assemble(stable, "stable", "1.1.0", 262990900, "v1.1.0", previous=start)
        live = self.root / "live"
        self.publish_feeds(self.root / "s", live)
        self.assertEqual(release_tools.main(["rebase", "--dist", str(beta), "--previous-channels", str(live)]), 0)
        self.publish_feeds(beta, live)
        self.assertEqual(release_tools.main(["rebase", "--dist", str(stable), "--previous-channels", str(live)]), 0)
        channels = [i["channel"] for i in release_tools.parse_appcast((stable / "channels" / "appcast.xml").read_bytes())]
        self.assertEqual(sorted(channels), ["beta", "stable", "stable"])
        self.assertEqual(release_tools.main(["verify", "--dist", str(stable), "--ed-public-key", self.fixture.public]), 0)

    def test_rebase_refuses_when_a_newer_build_is_out_and_keeps_the_other_platform(self):
        live = self.root / "live"
        newer = self.root / "newer"
        self.fixture.assemble(newer, "beta", "1.1.0-beta.2", 262991400, "v1.1.0-beta.2")
        self.publish_feeds(newer, live)
        older = self.root / "older"
        self.fixture.assemble(older, "beta", "1.1.0-beta.1", 262990900, "v1.1.0-beta.1")
        self.assertEqual(release_tools.main(["rebase", "--dist", str(older), "--previous-channels", str(live)]), 3)
        android_only = self.root / "android-only"
        self.fixture.assemble(android_only, "beta", "1.1.0-beta.3", 262991500, "v1.1.0-beta.3", mac=False)
        self.assertEqual(release_tools.main(["rebase", "--dist", str(android_only), "--previous-channels", str(live)]), 0)
        feed = json.loads((android_only / "channels" / "beta.json").read_text())
        self.assertEqual(feed["macos"]["build"], 262991400)
        self.assertFalse((android_only / "channels" / "appcast.xml").exists())

    def test_platform_missing_from_release_keeps_previous_entry(self):
        published = self.root / "published"
        first = self.root / "first"
        self.fixture.assemble(first, "beta", "1.1.0-beta.1", 263000000, "v1.1.0-beta.1")
        published.mkdir()
        (published / "beta.json").write_bytes((first / "channels" / "beta.json").read_bytes())
        second = self.root / "second"
        self.fixture.assemble(second, "beta", "1.1.0-beta.2", 263010000, "v1.1.0-beta.2", previous=published, mac=False)
        feed = json.loads((second / "channels" / "beta.json").read_text())
        self.assertEqual(feed["android"]["version"], "1.1.0-beta.2")
        self.assertEqual(feed["android"]["versionName"], "1.1.0-rev.1-beta.2")
        self.assertEqual(feed["macos"]["version"], "1.1.0-beta.1")
        self.assertEqual(feed["macos"]["shortVersion"], "1.1.0-rev.1-beta.1")

    def test_validation_rejects_foreign_assets(self):
        dist = self.root / "dist"
        self.fixture.assemble(dist, "beta", "1.1.0-beta.1", 262981315, "v1.1.0-beta.1")
        feed = json.loads((dist / "channels" / "beta.json").read_text())
        feed["android"]["url"] = "https://evil.example/x.apk"
        with self.assertRaises(release_tools.ReleaseError):
            release_tools.validate_feed(feed, "beta", self.props["EDITION_APP_ID"], self.props["UPDATE_ASSET_URL_PREFIX"])

    def test_committed_fixtures_are_current(self):
        # One feed per channel in the 1.0 scheme, read by the Android and macOS parser tests (and by their
        # copies of the 0.11.0-rev.1 Beta 3 parser). legacy-0.11-*.* are the feeds as published for Beta 3.
        for channel, version, build, tag in FIXTURES:
            dist = self.root / f"fixture-{channel}"
            self.fixture.assemble(dist, channel, version, build, tag, published="2026-11-16T12:00:00Z")
            generated = (dist / "channels" / f"{channel}.json").read_text()
            target = FIXTURE_DIR / f"{channel}.json"
            if os.environ.get("CONTINOID_UPDATE_FIXTURE") == "1":
                FIXTURE_DIR.mkdir(parents=True, exist_ok=True)
                target.write_text(generated)
            self.assertEqual(target.read_text(), generated, "run with CONTINOID_UPDATE_FIXTURE=1 to refresh the fixture")


# 0.11.0-rev.1 Beta 3, the build on every device when 1.0 started, and every 0.x build before it check feed
# names with this pattern and then the channel suffix (UpdateFeeds in UpdateLogic.kt and UpdateLogic.swift at
# v0.11.0-rev.1-beta.3). Android skips a feed that fails; it orders and installs by versionCode only.
BETA3_PATTERN = re.compile(r"^\d+\.\d+\.\d+-rev\.\d+(-(beta\.\d+|nightly\.\d{8}))?$")
BETA3_BUILD = 263191654
# The committed legacy feeds carry this edition's app id: the rebrand rewrote them in place, so the
# old-name parser below still reads them.
APP_ID = "com.continoid.app"
ASSET_PREFIX = "https://github.com/continoid/continoid/releases/download/"


def beta3_name_matches(name: str, channel: str) -> bool:
    if not BETA3_PATTERN.match(name):
        return False
    return {"stable": "-beta." not in name and "-nightly." not in name, "beta": "-beta." in name, "nightly": "-nightly." in name}[channel]


def beta3_android(feed: dict, channel: str):
    """UpdateFeeds.parseAndroid of Beta 3: (versionName, versionCode), None without Android, raises otherwise."""
    if feed["schema"] != 1 or feed["app"] != APP_ID or feed["channel"] != channel:
        raise ValueError("wrong feed")
    android = feed.get("android")
    if android is None:
        return None
    if not beta3_name_matches(android["versionName"], channel):
        raise ValueError(f"Version {android['versionName']} does not belong to {channel}")
    if not 0 < android["versionCode"] <= 2**31 - 1 or not android["url"].startswith(ASSET_PREFIX):
        raise ValueError("bad entry")
    if not re.match(r"^[0-9a-f]{64}$", android["sha256"]) or not 0 < android["size"] <= 150 * 1024 * 1024:
        raise ValueError("bad asset")
    return android["versionName"], android["versionCode"]


def beta3_macos(feed: dict, channel: str):
    """UpdateFeeds.parse of the Beta 3 Mac app (used by its tests; Sparkle reads the appcast)."""
    macos = feed.get("macos")
    if macos is None:
        return None
    if not beta3_name_matches(macos["shortVersion"], channel) or macos["build"] <= 0:
        raise ValueError(f"Version {macos['shortVersion']} does not belong to {channel}")
    return macos["shortVersion"], macos["build"]


class Beta3CompatibilityTests(unittest.TestCase):
    """Every device runs 0.11.0-rev.1 Beta 3 when 1.0 starts; it must see and order the 1.0 releases."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.fixture = ReleaseFixture(self.root)
        self.props = release_tools.load_properties()
        self.published = self.root / "published"
        self.published.mkdir()
        (self.published / "beta.json").write_bytes((FIXTURE_DIR / "legacy-0.11-beta.json").read_bytes())
        (self.published / "appcast.xml").write_bytes((FIXTURE_DIR / "legacy-0.11-appcast.xml").read_bytes())

    def tearDown(self):
        self.temp.cleanup()

    def test_beta3_reads_every_new_channel_feed_and_takes_the_newer_build(self):
        for channel, version, build, _ in FIXTURES:
            with self.subTest(channel=channel):
                feed = json.loads((FIXTURE_DIR / f"{channel}.json").read_text())
                name, code = beta3_android(feed, channel)
                self.assertEqual(name, versions.legacy_name(version))
                self.assertEqual(feed["android"]["version"], version)
                self.assertGreater(code, BETA3_BUILD)
                self.assertEqual(beta3_macos(feed, channel), (versions.legacy_name(version), build))
        # A phone on Beta reads stable.json and beta.json and installs the highest versionCode.
        candidates = [beta3_android(json.loads((FIXTURE_DIR / f"{c}.json").read_text()), c) for c in ("stable", "beta")]
        self.assertEqual(max(code for _, code in candidates if code > BETA3_BUILD), max(b for _, _, b, _ in FIXTURES))

    def test_beta3_would_have_skipped_a_feed_with_the_plain_name(self):
        # Why versionName keeps the old form: the plain 1.0 name fails Beta 3's pattern.
        for name, channel in (("1.1.0-beta.1", "beta"), ("1.1.0", "stable"), ("1.1.0-nightly.20261116", "nightly")):
            self.assertFalse(beta3_name_matches(name, channel))
            self.assertTrue(beta3_name_matches(versions.legacy_name(name), channel))

    def test_first_beta_merges_into_the_feeds_published_for_beta3(self):
        dist = self.root / "b1"
        self.assertEqual(self.fixture.assemble(dist, "beta", "1.1.0-beta.1", 263201200, "v1.1.0-beta.1", previous=self.published), 0)
        self.assertEqual(release_tools.main(["verify", "--dist", str(dist), "--ed-public-key", self.fixture.public]), 0)
        items = release_tools.parse_appcast((dist / "channels" / "appcast.xml").read_bytes())
        self.assertEqual(items[0]["shortVersion"], "1.1.0-beta.1")
        self.assertEqual(items[0]["channel"], "beta")
        # Sparkle compares sparkle:version (the build) with CFBundleVersion: the new item is newer than Beta 3's.
        self.assertGreater(int(items[0]["version"]), BETA3_BUILD)
        self.assertIn("0.11.0-rev.1-beta.3", [i["shortVersion"] for i in items])
        self.assertEqual([int(i["version"]) for i in items], sorted((int(i["version"]) for i in items), reverse=True))
        self.assertLessEqual(sum(1 for i in items if i["channel"] == "beta"), release_tools.APPCAST_RETENTION["beta"])
        # And a rebase on the same published feeds (publish.sh) gives the same result.
        self.assertEqual(release_tools.main(["rebase", "--dist", str(dist), "--previous-channels", str(self.published)]), 0)
        feed = json.loads((dist / "channels" / "beta.json").read_text())
        self.assertEqual((feed["android"]["versionName"], feed["android"]["versionCode"]), ("1.1.0-rev.1-beta.1", 263201200))

    def test_a_build_older_than_beta3_is_refused(self):
        code = self.fixture.assemble(self.root / "old", "beta", "1.1.0-beta.1", BETA3_BUILD - 1, "v1.1.0-beta.1", previous=self.published)
        self.assertEqual(code, 1)

    def test_published_beta3_feed_is_still_valid(self):
        # The feeds published for Beta 3 (com.continoid.app) still pass the validator under their own app id.
        feed = json.loads((FIXTURE_DIR / "legacy-0.11-beta.json").read_text())
        release_tools.validate_feed(feed, "beta", APP_ID, ASSET_PREFIX)
        self.assertEqual(release_tools.entry_version(feed["android"], "versionName"), "0.11.0-rev.1-beta.3")

    def test_feed_names_must_stay_readable_by_beta3(self):
        dist = self.root / "dist"
        self.fixture.assemble(dist, "beta", "1.1.0-beta.1", 263201200, "v1.1.0-beta.1")
        good = json.loads((dist / "channels" / "beta.json").read_text())
        for platform, key, bad in (("android", "versionName", "1.1.0-beta.1"), ("android", "versionName", "1.1.0-rev.1-beta.2"),
                                   ("macos", "shortVersion", "1.1.0-beta.1"), ("android", "version", "1.1.0-beta.x")):
            with self.subTest(platform=platform, key=key, value=bad):
                feed = json.loads(json.dumps(good))
                feed[platform][key] = bad
                with self.assertRaises(release_tools.ReleaseError):
                    release_tools.validate_feed(feed, "beta", self.props["EDITION_APP_ID"], self.props["UPDATE_ASSET_URL_PREFIX"])

    def test_promotion_rebuild_reaches_beta_and_stable_users(self):
        beta = self.root / "beta"
        self.fixture.assemble(beta, "beta", "1.1.0-beta.3", 263220900, "v1.1.0-beta.3", previous=self.published)
        live = self.root / "live"
        live.mkdir()
        for name in ("beta.json", "appcast.xml"):
            (live / name).write_bytes((beta / "channels" / name).read_bytes())
        stable = self.root / "stable"
        self.assertEqual(self.fixture.assemble(stable, "stable", "1.1.0", 263241200, "v1.1.0", previous=live), 0)
        feed = json.loads((stable / "channels" / "stable.json").read_text())
        self.assertEqual((feed["android"]["versionName"], feed["android"]["versionCode"]), ("1.1.0-rev.1", 263241200))
        items = release_tools.parse_appcast((stable / "channels" / "appcast.xml").read_bytes())
        self.assertEqual((items[0]["shortVersion"], items[0]["channel"]), ("1.1.0", "stable"))
        self.assertGreater(int(items[0]["version"]), 263220900)


FIXTURES = (
    ("beta", "1.1.0-beta.1", 263201200, "v1.1.0-beta.1"),
    ("stable", "1.1.0", 263241200, "v1.1.0"),
)

if __name__ == "__main__":
    unittest.main()
