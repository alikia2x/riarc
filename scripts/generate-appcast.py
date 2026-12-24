#!/usr/bin/env python3
"""Generate or update a Sparkle-compatible RiArc appcast XML feed."""

from __future__ import annotations

import argparse
import base64
import binascii
from datetime import datetime, timezone
from email.utils import format_datetime
import hashlib
from pathlib import Path
import subprocess
import sys
from urllib.parse import urlparse
import xml.dom.minidom as minidom
import xml.etree.ElementTree as ET


SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"
RIARC_NS = "https://riarc.app/xml-namespaces/update"

ET.register_namespace("sparkle", SPARKLE_NS)
ET.register_namespace("dc", DC_NS)
ET.register_namespace("riarc", RIARC_NS)


def compute_sha256_and_size(archive_path: Path) -> tuple[str, int]:
    """Return (lowercase_hex_sha256, byte_size) for archive_path."""
    digest = hashlib.sha256()
    total_size = 0
    with archive_path.open("rb") as handle:
        while True:
            chunk = handle.read(65536)
            if not chunk:
                break
            digest.update(chunk)
            total_size += len(chunk)
    return digest.hexdigest(), total_size


def sign_archive_ed25519(archive_path: Path, private_key_pem: Path) -> str:
    """Sign archive_path with an Ed25519 PEM private key using openssl and return base64."""
    proc = subprocess.run(
        [
            "openssl",
            "pkeyutl",
            "-sign",
            "-rawin",
            "-inkey",
            str(private_key_pem),
            "-in",
            str(archive_path),
        ],
        capture_output=True,
        check=False,
    )
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"Ed25519 signing failed: {err}")
    if len(proc.stdout) != 64:
        raise RuntimeError(
            f"Expected 64-byte Ed25519 signature, got {len(proc.stdout)} bytes"
        )
    return base64.b64encode(proc.stdout).decode("ascii")


def validate_ed25519_signature(signature_b64: str) -> str:
    """Validate that signature_b64 decodes to a 64-byte Ed25519 signature."""
    try:
        raw = base64.b64decode(signature_b64, validate=True)
    except (binascii.Error, ValueError) as exc:
        raise ValueError("Ed25519 signature must be valid base64") from exc
    if len(raw) != 64:
        raise ValueError(
            f"Ed25519 signature must decode to 64 bytes (got {len(raw)})"
        )
    return signature_b64


def validate_https_url(url: str, label: str) -> str:
    """Ensure url is a valid https:// URL."""
    parsed = urlparse(url)
    if parsed.scheme != "https" or not parsed.netloc:
        raise ValueError(f"{label} must be a valid https:// URL (got: {url})")
    return url


def build_release_item(
    *,
    version: str,
    short_version: str,
    download_url: str,
    archive_size: int,
    sha256_hex: str,
    chromium_version: str,
    min_system_version: str = "14.0",
    channel: str = "stable",
    ed_signature: str = "",
    release_notes: str = "",
    pub_date: str = "",
    mime_type: str = "application/octet-stream",
) -> ET.Element:
    """Build a Sparkle-compatible <item> element for a RiArc release."""
    if not version.strip():
        raise ValueError("version must not be empty")
    if not short_version.strip():
        raise ValueError("short_version must not be empty")
    if not chromium_version.strip():
        raise ValueError("chromium_version must not be empty")
    if archive_size <= 0:
        raise ValueError("archive_size must be positive")
    validate_https_url(download_url, "download_url")
    if ed_signature:
        validate_ed25519_signature(ed_signature)

    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"Version {short_version}"

    effective_pub_date = pub_date.strip() or format_datetime(
        datetime.now(timezone.utc), usegmt=True
    )
    ET.SubElement(item, "pubDate").text = effective_pub_date
    ET.SubElement(item, f"{{{SPARKLE_NS}}}version").text = version.strip()
    ET.SubElement(item, f"{{{SPARKLE_NS}}}shortVersionString").text = (
        short_version.strip()
    )
    ET.SubElement(item, f"{{{SPARKLE_NS}}}minimumSystemVersion").text = (
        min_system_version.strip()
    )
    normalized_channel = channel.strip().lower()
    if normalized_channel and normalized_channel != "stable":
        ET.SubElement(item, f"{{{SPARKLE_NS}}}channel").text = normalized_channel
    ET.SubElement(item, f"{{{RIARC_NS}}}chromiumVersion").text = (
        chromium_version.strip()
    )

    if release_notes.strip():
        ET.SubElement(item, "description").text = release_notes.strip()

    enclosure_attrib = {
        "url": download_url,
        "length": str(archive_size),
        "type": mime_type,
        f"{{{SPARKLE_NS}}}version": version.strip(),
        f"{{{SPARKLE_NS}}}shortVersionString": short_version.strip(),
        f"{{{SPARKLE_NS}}}sha256": sha256_hex.lower(),
    }
    if ed_signature:
        enclosure_attrib[f"{{{SPARKLE_NS}}}edSignature"] = ed_signature
    ET.SubElement(item, "enclosure", enclosure_attrib)
    return item


def build_appcast_xml(
    item: ET.Element,
    *,
    existing_xml: str | None = None,
    feed_title: str = "RiArc Updates",
    feed_link: str = "https://riarc.app",
    feed_description: str = "Most recent releases of RiArc for macOS.",
) -> str:
    """Create or prepend a release item into a Sparkle-compatible appcast XML document."""
    if existing_xml is not None:
        rss = ET.fromstring(existing_xml)
        channel_el = rss.find("channel")
        if channel_el is None:
            raise ValueError("Existing appcast XML is missing <channel>")
    else:
        rss = ET.Element("rss", {"version": "2.0"})
        channel_el = ET.SubElement(rss, "channel")
        ET.SubElement(channel_el, "title").text = feed_title
        ET.SubElement(channel_el, "link").text = feed_link
        ET.SubElement(channel_el, "description").text = feed_description
        ET.SubElement(channel_el, "language").text = "en"

    new_version = item.findtext(f"{{{SPARKLE_NS}}}version")
    new_channel = item.findtext(f"{{{SPARKLE_NS}}}channel") or "stable"

    # Remove any prior entry for the same (version, channel) before prepending.
    for existing_item in list(channel_el.findall("item")):
        ex_version = existing_item.findtext(f"{{{SPARKLE_NS}}}version")
        ex_channel = existing_item.findtext(f"{{{SPARKLE_NS}}}channel") or "stable"
        if ex_version == new_version and ex_channel == new_channel:
            channel_el.remove(existing_item)

    first_item_index = next(
        (idx for idx, child in enumerate(channel_el) if child.tag == "item"),
        len(channel_el),
    )
    channel_el.insert(first_item_index, item)

    raw_xml = ET.tostring(rss, encoding="utf-8", xml_declaration=True)
    parsed = minidom.parseString(raw_xml)
    pretty = parsed.toprettyxml(indent="  ", encoding="utf-8").decode("utf-8")
    lines = [line for line in pretty.splitlines() if line.strip()]
    return "\n".join(lines) + "\n"


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Generate or update a Sparkle-compatible RiArc appcast XML feed."
    )
    parser.add_argument(
        "--archive",
        required=True,
        type=Path,
        help="Path to the release archive (.zip or .dmg) to hash and optionally sign.",
    )
    parser.add_argument(
        "--url",
        required=True,
        help="Public HTTPS download URL for the release archive.",
    )
    parser.add_argument(
        "--version",
        required=True,
        help="Monotonic bundle build version (CFBundleVersion / sparkle:version).",
    )
    parser.add_argument(
        "--short-version",
        required=True,
        help="Human-readable release version (CFBundleShortVersionString).",
    )
    parser.add_argument(
        "--chromium-version",
        required=True,
        help="Embedded Chromium version shipped in this release.",
    )
    parser.add_argument(
        "--min-system-version",
        default="14.0",
        help="Minimum supported macOS version (default: 14.0).",
    )
    parser.add_argument(
        "--channel",
        default="stable",
        help="Update channel name (default: stable; omitted from XML when stable).",
    )
    parser.add_argument(
        "--mime-type",
        default="application/octet-stream",
        help="Enclosure MIME type (default: application/octet-stream).",
    )
    parser.add_argument(
        "--pub-date",
        default="",
        help="Optional RFC 2822 publication date (defaults to current UTC time).",
    )
    notes_group = parser.add_mutually_exclusive_group()
    notes_group.add_argument(
        "--release-notes",
        default="",
        help="Inline HTML or plain-text release notes.",
    )
    notes_group.add_argument(
        "--release-notes-file",
        type=Path,
        help="Path to a file containing HTML or plain-text release notes.",
    )
    sig_group = parser.add_mutually_exclusive_group()
    sig_group.add_argument(
        "--ed-signature",
        default="",
        help="Pre-computed base64 Ed25519 signature of the archive.",
    )
    sig_group.add_argument(
        "--ed-private-key",
        type=Path,
        help="Path to an Ed25519 PEM private key used to sign the archive via openssl.",
    )
    parser.add_argument(
        "--existing",
        type=Path,
        help="Optional existing appcast XML file to prepend the new release item into.",
    )
    parser.add_argument(
        "--feed-title",
        default="RiArc Updates",
        help="Appcast channel title (default: RiArc Updates).",
    )
    parser.add_argument(
        "--feed-link",
        default="https://riarc.app",
        help="Appcast channel link (default: https://riarc.app).",
    )
    parser.add_argument(
        "--output",
        type=Path,
        help="Output appcast XML path (writes to stdout if omitted).",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)

    if not args.archive.is_file():
        sys.stderr.write(f"Archive not found: {args.archive}\n")
        return 2

    release_notes = args.release_notes
    if args.release_notes_file is not None:
        if not args.release_notes_file.is_file():
            sys.stderr.write(
                f"Release notes file not found: {args.release_notes_file}\n"
            )
            return 2
        release_notes = args.release_notes_file.read_text(encoding="utf-8")

    sha256_hex, archive_size = compute_sha256_and_size(args.archive)

    ed_signature = args.ed_signature
    if args.ed_private_key is not None:
        if not args.ed_private_key.is_file():
            sys.stderr.write(
                f"Ed25519 private key not found: {args.ed_private_key}\n"
            )
            return 2
        ed_signature = sign_archive_ed25519(args.archive, args.ed_private_key)

    existing_xml = None
    if args.existing is not None:
        if not args.existing.is_file():
            sys.stderr.write(f"Existing appcast not found: {args.existing}\n")
            return 2
        existing_xml = args.existing.read_text(encoding="utf-8")

    try:
        item = build_release_item(
            version=args.version,
            short_version=args.short_version,
            download_url=args.url,
            archive_size=archive_size,
            sha256_hex=sha256_hex,
            chromium_version=args.chromium_version,
            min_system_version=args.min_system_version,
            channel=args.channel,
            ed_signature=ed_signature,
            release_notes=release_notes,
            pub_date=args.pub_date,
            mime_type=args.mime_type,
        )
        xml_output = build_appcast_xml(
            item,
            existing_xml=existing_xml,
            feed_title=args.feed_title,
            feed_link=args.feed_link,
        )
    except ValueError as exc:
        sys.stderr.write(f"Invalid appcast argument: {exc}\n")
        return 2

    if args.output is not None:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        tmp_path = args.output.with_suffix(args.output.suffix + ".tmp")
        tmp_path.write_text(xml_output, encoding="utf-8")
        tmp_path.replace(args.output)
    else:
        sys.stdout.write(xml_output)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
