#!/usr/bin/env python3
"""Focused checks for update metadata injection and release preflight."""

import os
import plistlib
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CONFIG_TOOL = ROOT / "Scripts/build/update-config.py"
FEED_ENV = "HALCYON_UPDATE_FEED_URL"
CHANNEL_ENV = "HALCYON_UPDATE_CHANNEL"
DOWNLOAD_PREFIX_ENV = "HALCYON_UPDATE_DOWNLOAD_URL_PREFIX"
SEED_ENV = "HALCYON_UPDATE_APPCAST_SEED"
INITIALIZE_ENV = "HALCYON_UPDATE_INITIALIZE_APPCAST"


def clean_environment(**values):
    environment = os.environ.copy()
    for key in (FEED_ENV, CHANNEL_ENV, DOWNLOAD_PREFIX_ENV, SEED_ENV, INITIALIZE_ENV):
        environment.pop(key, None)
    environment.update(values)
    return environment


def run_config(*arguments, environment):
    return subprocess.run(
        [sys.executable, str(CONFIG_TOOL), *map(str, arguments)],
        env=environment,
        capture_output=True,
        text=True,
        check=False,
    )


class UpdatePackagingTests(unittest.TestCase):
    def test_unconfigured_build_removes_feed_and_disables_checks(self):
        with tempfile.TemporaryDirectory() as temporary:
            plist_path = Path(temporary) / "Info.plist"
            plist_path.write_bytes(
                plistlib.dumps(
                    {
                        "CFBundleIdentifier": "com.serein.halcyon",
                        "SUFeedURL": "https://private.example.invalid/appcast.xml",
                        "SUEnableAutomaticChecks": True,
                        "SUPublicEDKey": "public-key",
                    }
                )
            )
            environment = clean_environment()
            self.assertEqual(run_config("validate-build", environment=environment).returncode, 0)
            result = run_config("configure-plist", plist_path, environment=environment)
            self.assertEqual(result.returncode, 0, result.stderr)
            configured = plistlib.loads(plist_path.read_bytes())
            self.assertNotIn("SUFeedURL", configured)
            self.assertFalse(configured["SUEnableAutomaticChecks"])
            self.assertEqual(configured["HalcyonUpdateChannel"], "stable")
            self.assertEqual(configured["SUPublicEDKey"], "public-key")

    def test_configured_build_injects_beta_feed_without_forcing_auto_download(self):
        with tempfile.TemporaryDirectory() as temporary:
            plist_path = Path(temporary) / "Info.plist"
            plist_path.write_bytes(plistlib.dumps({"SUEnableAutomaticChecks": False}))
            environment = clean_environment(
                **{
                    CHANNEL_ENV: "beta",
                    FEED_ENV: "https://updates.example.test/appcast.xml",
                }
            )
            result = run_config("configure-plist", plist_path, environment=environment)
            self.assertEqual(result.returncode, 0, result.stderr)
            configured = plistlib.loads(plist_path.read_bytes())
            self.assertEqual(configured["SUFeedURL"], environment[FEED_ENV])
            self.assertEqual(configured["HalcyonUpdateChannel"], "beta")
            self.assertFalse(configured["SUEnableAutomaticChecks"])

    def test_app_and_widget_build_versions_match_without_static_feed(self):
        app = plistlib.loads((ROOT / "Resources/App/Info.plist").read_bytes())
        widget = plistlib.loads((ROOT / "Resources/Widget/Info.plist").read_bytes())
        self.assertEqual(app["CFBundleVersion"], widget["CFBundleVersion"])
        self.assertNotIn("SUFeedURL", app)

    def test_build_rejects_bad_feed_urls_and_channels(self):
        invalid_urls = (
            "http://updates.example.test/appcast.xml",
            "https://user:password@updates.example.test/appcast.xml",
            "https://updates.example.test/appcast.xml?token=x",
            "https://updates.example.test/appcast.xml#fragment",
        )
        for url in invalid_urls:
            with self.subTest(url=url):
                result = run_config("validate-build", environment=clean_environment(**{FEED_ENV: url}))
                self.assertNotEqual(result.returncode, 0)
        invalid_channel = run_config("validate-build", environment=clean_environment(**{CHANNEL_ENV: "preview"}))
        self.assertNotEqual(invalid_channel.returncode, 0)

    def test_release_requires_explicit_channel_feed_download_prefix_and_seed_policy(self):
        missing = run_config("validate-release", environment=clean_environment())
        self.assertNotEqual(missing.returncode, 0)
        common = {
            CHANNEL_ENV: "beta",
            FEED_ENV: "https://updates.example.test/appcast.xml",
            DOWNLOAD_PREFIX_ENV: "https://downloads.example.test/halcyon/v3/",
        }
        initialized = run_config(
            "validate-release",
            environment=clean_environment(**common, **{INITIALIZE_ENV: "1"}),
        )
        self.assertEqual(initialized.returncode, 0, initialized.stderr)
        conflict = run_config(
            "validate-release",
            environment=clean_environment(**common, **{SEED_ENV: "/tmp/feed.xml", INITIALIZE_ENV: "1"}),
        )
        self.assertNotEqual(conflict.returncode, 0)

if __name__ == "__main__":
    unittest.main()
