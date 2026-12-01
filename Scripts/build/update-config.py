#!/usr/bin/env python3
"""Validate update-feed settings and apply them to a staged app Info.plist."""

from __future__ import annotations

import os
import plistlib
import sys
import xml.etree.ElementTree as ET
from pathlib import Path
from urllib.parse import urlsplit

CHANNELS = {"stable", "beta"}
FEED_ENV = "HALCYON_UPDATE_FEED_URL"
CHANNEL_ENV = "HALCYON_UPDATE_CHANNEL"
DOWNLOAD_PREFIX_ENV = "HALCYON_UPDATE_DOWNLOAD_URL_PREFIX"
SEED_ENV = "HALCYON_UPDATE_APPCAST_SEED"
INITIALIZE_ENV = "HALCYON_UPDATE_INITIALIZE_APPCAST"
SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"


class ConfigurationError(Exception):
    pass


def validate_https_url(value: str, name: str, *, trailing_slash: bool = False) -> str:
    if value != value.strip() or any(ord(character) < 33 or ord(character) == 127 for character in value):
        raise ConfigurationError(f"{name} must not contain whitespace or control characters")
    if not value or "?" in value or "#" in value:
        raise ConfigurationError(f"{name} must be an HTTPS URL without a query or fragment")
    try:
        parts = urlsplit(value)
        port = parts.port
    except ValueError as error:
        raise ConfigurationError(f"{name} is not a valid HTTPS URL") from error
    if parts.scheme != "https" or not parts.hostname or not parts.netloc:
        raise ConfigurationError(f"{name} must be an HTTPS URL with a host")
    if parts.username is not None or parts.password is not None or "@" in parts.netloc:
        raise ConfigurationError(f"{name} must not contain credentials")
    if port is not None and not 1 <= port <= 65535:
        raise ConfigurationError(f"{name} has an invalid port")
    if trailing_slash and not value.endswith("/"):
        raise ConfigurationError(f"{name} must end with '/' so it is an enclosure URL prefix")
    return value


def validate_seed(path: Path) -> None:
    if not path.is_file():
        raise ConfigurationError(f"{SEED_ENV} must point to a readable local appcast file")
    try:
        root = ET.parse(path).getroot()
    except (OSError, ET.ParseError) as error:
        raise ConfigurationError(f"{SEED_ENV} is not a readable appcast XML file") from error
    channel = root.find("channel") if root.tag == "rss" else None
    items = channel.findall("item") if channel is not None else []
    if not items:
        raise ConfigurationError(f"{SEED_ENV} must contain at least one existing appcast item; use {INITIALIZE_ENV}=1 only for a new index")
    for item in items:
        enclosure = item.find("enclosure")
        if enclosure is None or not enclosure.get("url"):
            raise ConfigurationError(f"{SEED_ENV} contains an appcast item without an enclosure URL")
        enclosure_url = enclosure.attrib["url"]
        parts = urlsplit(enclosure_url)
        if parts.scheme != "https" or not parts.hostname or parts.username is not None or parts.password is not None:
            raise ConfigurationError(f"{SEED_ENV} contains an enclosure URL that is not a credential-free HTTPS URL")
        if parts.port is not None and not 1 <= parts.port <= 65535:
            raise ConfigurationError(f"{SEED_ENV} contains an invalid enclosure port")


def appcast_item_key(item: ET.Element) -> tuple[str, str, str]:
    version = item.find(f"{{{SPARKLE_NS}}}version")
    channel = item.find(f"{{{SPARKLE_NS}}}channel")
    enclosure = item.find("enclosure")
    return (
        version.text if version is not None and version.text else "",
        channel.text if channel is not None and channel.text else "",
        enclosure.get("url", "") if enclosure is not None else "",
    )


def validate_appcast(path: Path, build: str, settings: dict[str, str | Path | None]) -> None:
    try:
        root = ET.parse(path).getroot()
    except (OSError, ET.ParseError) as error:
        raise ConfigurationError("generated appcast is not readable RSS XML") from error
    channel_element = root.find("channel") if root.tag == "rss" else None
    items = channel_element.findall("item") if channel_element is not None else []
    if not items:
        raise ConfigurationError("generated appcast has no RSS items")

    expected_channel = "beta" if settings["channel"] == "beta" else ""
    download_prefix = settings["download_prefix"]
    current_item_found = False
    output_keys = {appcast_item_key(item) for item in items}
    for item in items:
        version, channel, enclosure_url = appcast_item_key(item)
        if version != build:
            continue
        enclosure = item.find("enclosure")
        signature = enclosure.get(f"{{{SPARKLE_NS}}}edSignature", "") if enclosure is not None else ""
        if channel == expected_channel and enclosure_url.startswith(str(download_prefix)) and signature:
            current_item_found = True
    if not current_item_found:
        raise ConfigurationError("generated appcast lacks the signed update for the selected channel and download prefix")

    seed_path = settings["seed_path"]
    if seed_path is not None:
        seed_root = ET.parse(seed_path).getroot()
        seed_channel = seed_root.find("channel")
        seed_items = seed_channel.findall("item") if seed_channel is not None else []
        missing = {appcast_item_key(item) for item in seed_items} - output_keys
        if missing:
            raise ConfigurationError("generated appcast did not preserve every trusted seed item")


def load_settings(*, release: bool) -> dict[str, str | Path | None]:
    raw_channel = os.environ.get(CHANNEL_ENV)
    if release and raw_channel is None:
        raise ConfigurationError(f"set {CHANNEL_ENV} to stable or beta")
    channel = raw_channel or "stable"
    if channel not in CHANNELS:
        raise ConfigurationError(f"{CHANNEL_ENV} must be exactly stable or beta")

    feed_url = os.environ.get(FEED_ENV) or None
    download_prefix = os.environ.get(DOWNLOAD_PREFIX_ENV) or None
    if feed_url:
        validate_https_url(feed_url, FEED_ENV)
    if download_prefix:
        validate_https_url(download_prefix, DOWNLOAD_PREFIX_ENV, trailing_slash=True)

    seed_text = os.environ.get(SEED_ENV) or None
    initialize = os.environ.get(INITIALIZE_ENV)
    if initialize not in (None, "", "1"):
        raise ConfigurationError(f"{INITIALIZE_ENV} must be exactly 1 when used")
    initialize_new_index = initialize == "1"

    if release:
        if not feed_url:
            raise ConfigurationError(f"set {FEED_ENV} to the persistent HTTPS appcast index URL")
        if not download_prefix:
            raise ConfigurationError(f"set {DOWNLOAD_PREFIX_ENV} to the actual HTTPS enclosure download prefix, including its trailing slash")
        if bool(seed_text) == initialize_new_index:
            raise ConfigurationError(f"set exactly one of {SEED_ENV} (a trusted local appcast copy) or {INITIALIZE_ENV}=1 (first-time empty index)")

    if seed_text and seed_text.startswith("~"):
        raise ConfigurationError(f"{SEED_ENV} must use a path without '~'; provide the absolute local appcast path")
    seed_path = Path(seed_text) if seed_text else None
    if seed_path is not None:
        validate_seed(seed_path)

    return {
        "channel": channel,
        "feed_url": feed_url,
        "download_prefix": download_prefix,
        "seed_path": seed_path,
        "initialize_new_index": initialize_new_index,
    }


def configure_plist(path: Path, settings: dict[str, str | Path | None]) -> None:
    with path.open("rb") as plist_file:
        info = plistlib.load(plist_file)
    info["HalcyonUpdateChannel"] = settings["channel"]
    feed_url = settings["feed_url"]
    if feed_url:
        info["SUFeedURL"] = feed_url
    else:
        info.pop("SUFeedURL", None)
        info["SUEnableAutomaticChecks"] = False
    path.write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_XML, sort_keys=False))


def main() -> int:
    commands = {"validate-build", "validate-release", "configure-plist", "validate-appcast"}
    if len(sys.argv) < 2 or sys.argv[1] not in commands:
        print("usage: update-config.py validate-build|validate-release|configure-plist [Info.plist]|validate-appcast <appcast.xml> <CFBundleVersion>", file=sys.stderr)
        return 2
    command = sys.argv[1]
    expected_arguments = {
        "validate-build": 2,
        "validate-release": 2,
        "configure-plist": 3,
        "validate-appcast": 4,
    }[command]
    if len(sys.argv) != expected_arguments:
        print(f"{command} received the wrong number of arguments", file=sys.stderr)
        return 2
    try:
        settings = load_settings(release=command in {"validate-release", "validate-appcast"})
        if command == "configure-plist":
            configure_plist(Path(sys.argv[2]), settings)
        elif command == "validate-appcast":
            validate_appcast(Path(sys.argv[2]), sys.argv[3], settings)
    except (ConfigurationError, OSError, plistlib.InvalidFileException, ET.ParseError, ValueError) as error:
        print(f"update-config: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
