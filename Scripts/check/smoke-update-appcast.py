#!/usr/bin/env python3
"""Exercise Sparkle 2.10.1 appcast channel history with temporary local artifacts only."""

from __future__ import annotations

import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GENERATOR = ROOT / ".build/artifacts/sparkle/Sparkle/bin/generate_appcast"
CONFIG_TOOL = ROOT / "Scripts/build/update-config.py"
FEED_URL = "https://updates.example.test/appcast.xml"
SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
SWIFT_KEYGEN = (
    "import CryptoKit; "
    "let key = Curve25519.Signing.PrivateKey(); "
    "print(key.rawRepresentation.base64EncodedString()); "
    "print(key.publicKey.rawRepresentation.base64EncodedString())"
)


def run(command: list[str], *, environment: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    result = subprocess.run(command, env=environment, capture_output=True, text=True, check=False)
    if result.returncode:
        raise RuntimeError(
            f"command failed ({result.returncode}): {' '.join(command)}\n"
            f"stdout:\n{result.stdout}\nstderr:\n{result.stderr}"
        )
    return result


def appcast_items(path: Path) -> list[ET.Element]:
    root = ET.parse(path).getroot()
    channel = root.find("channel") if root.tag == "rss" else None
    if channel is None:
        raise RuntimeError("Sparkle generated an appcast without an RSS channel")
    return channel.findall("item")


def version_channel(item: ET.Element) -> tuple[str, str]:
    version = item.find(f"{{{SPARKLE_NS}}}version")
    channel = item.find(f"{{{SPARKLE_NS}}}channel")
    return (
        version.text if version is not None and version.text else "",
        channel.text if channel is not None and channel.text else "",
    )


def create_archive(
    updates: Path,
    build: str,
    marketing_version: str,
    public_key: str,
    channel: str,
) -> None:
    app = updates / "Halcyon.app"
    contents = app / "Contents"
    executable_dir = contents / "MacOS"
    executable_dir.mkdir(parents=True)
    (contents / "Resources").mkdir()
    executable = executable_dir / "Halcyon"
    source = updates / "main.c"
    source.write_text("int main(void) { return 0; }\n", encoding="ascii")
    run(["/usr/bin/clang", "-o", str(executable), str(source)])
    source.unlink()
    info = {
        "CFBundleExecutable": "Halcyon",
        "CFBundleIdentifier": "com.serein.halcyon",
        "CFBundleName": "Halcyon",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": marketing_version,
        "CFBundleVersion": build,
        "LSMinimumSystemVersion": "13.0",
        "SUEnableAutomaticChecks": True,
        "SUFeedURL": FEED_URL,
        "SUPublicEDKey": public_key,
        "HalcyonUpdateChannel": channel,
    }
    with (contents / "Info.plist").open("wb") as plist_file:
        plistlib.dump(info, plist_file)
    run(
        [
            "/usr/bin/codesign",
            "--force",
            "--sign",
            "-",
            "--identifier",
            "com.serein.halcyon",
            str(app),
        ]
    )
    run(["/usr/bin/ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(app), str(updates / "Halcyon.zip")])
    shutil.rmtree(app)


def validate_with_packager(
    appcast_path: Path,
    build: str,
    channel: str,
    prefix: str,
    seed: Path | None,
) -> None:
    environment = os.environ.copy()
    for name in (
        "HALCYON_UPDATE_CHANNEL",
        "HALCYON_UPDATE_FEED_URL",
        "HALCYON_UPDATE_DOWNLOAD_URL_PREFIX",
        "HALCYON_UPDATE_APPCAST_SEED",
        "HALCYON_UPDATE_INITIALIZE_APPCAST",
    ):
        environment.pop(name, None)
    environment.update(
        {
            "HALCYON_UPDATE_CHANNEL": channel,
            "HALCYON_UPDATE_FEED_URL": FEED_URL,
            "HALCYON_UPDATE_DOWNLOAD_URL_PREFIX": prefix,
        }
    )
    if seed is None:
        environment["HALCYON_UPDATE_INITIALIZE_APPCAST"] = "1"
    else:
        environment["HALCYON_UPDATE_APPCAST_SEED"] = str(seed)
    run([sys.executable, str(CONFIG_TOOL), "validate-appcast", str(appcast_path), build], environment=environment)


def generate(
    generator: Path,
    private_key_path: Path,
    updates: Path,
    channel: str,
    prefix: str,
    home: Path,
) -> str:
    command = [
        str(generator),
        "--ed-key-file",
        str(private_key_path),
        "--download-url-prefix",
        prefix,
        "--maximum-versions",
        "0",
        "--maximum-deltas",
        "0",
    ]
    if channel == "beta":
        command.extend(["--channel", "beta"])
    command.append(str(updates))
    environment = os.environ.copy()
    environment["HOME"] = str(home)
    result = run(command, environment=environment)
    return " ".join(line.strip() for line in result.stdout.splitlines() if line.strip()) or "(no stdout)"


def main() -> int:
    resolved = json.loads((ROOT / "Package.resolved").read_text(encoding="utf-8"))
    sparkle = next((pin for pin in resolved["pins"] if pin.get("identity") == "sparkle"), None)
    if sparkle is None or sparkle["state"].get("version") != "2.10.1":
        raise RuntimeError("Package.resolved must pin Sparkle 2.10.1 for this smoke test")
    if not GENERATOR.is_file() or not os.access(GENERATOR, os.X_OK):
        raise RuntimeError(f"Sparkle 2.10.1 generator is missing: {GENERATOR}")
    help_text = run([str(GENERATOR), "--help"]).stdout
    for option in ("--ed-key-file", "--channel", "--maximum-versions", "--maximum-deltas"):
        if option not in help_text:
            raise RuntimeError(f"Sparkle generator does not expose expected option {option}")

    with tempfile.TemporaryDirectory(prefix="halcyon-appcast-smoke-") as temporary:
        workspace = Path(temporary)
        home = workspace / "home"
        (home / "Library/Caches").mkdir(parents=True)
        key_result = run(["/usr/bin/swift", "-e", SWIFT_KEYGEN], environment={**os.environ, "HOME": str(home)})
        private_key, public_key = key_result.stdout.splitlines()[:2]
        private_key_path = workspace / "temporary-ed25519-key.txt"
        private_key_path.write_text(private_key + "\n", encoding="ascii")
        private_key_path.chmod(0o600)

        phases = (
            ("stable", "1", "0.1.0", "https://downloads.example.test/stable/1/"),
            ("beta", "2", "0.2.0", "https://downloads.example.test/beta/2/"),
            ("stable", "3", "0.3.0", "https://downloads.example.test/stable/3/"),
        )
        seed: Path | None = None
        outputs: list[str] = []
        for channel, build, marketing_version, prefix in phases:
            updates = workspace / f"updates-{channel}-{build}"
            updates.mkdir()
            create_archive(updates, build, marketing_version, public_key, channel)
            if seed is not None:
                shutil.copy2(seed, updates / "appcast.xml")
            generator_output = generate(GENERATOR, private_key_path, updates, channel, prefix, home)
            appcast_path = updates / "appcast.xml"
            validate_with_packager(appcast_path, build, channel, prefix, seed)
            next_seed = workspace / f"trusted-seed-after-{channel}-{build}.xml"
            shutil.copy2(appcast_path, next_seed)
            seed = next_seed
            outputs.append(f"{channel} build {build}: {generator_output}")

        final_items = appcast_items(seed)
        retained = {version_channel(item) for item in final_items}
        expected = {("1", ""), ("2", "beta"), ("3", "")}
        if not expected.issubset(retained):
            raise RuntimeError(f"final feed does not retain stable→beta→stable items: {sorted(retained)}")
        print("Sparkle 2.10.1 generator output:")
        for output in outputs:
            print(f"  {output}")
        print(f"Final local appcast channel/version pairs: {sorted(retained)}")
        print("Seed preservation validated for stable → beta → stable; no production keychain, network, or DMG used.")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:
        print(f"smoke-update-appcast: {error}", file=sys.stderr)
        raise SystemExit(1)
