#!/usr/bin/env python3
"""Live Arc interactive exploration and side-by-side parity verification CLI.

Provides read-only inspection, exact 2x Retina window capture, deterministic
input interaction and video recording, frame-by-frame motion curve extraction,
side-by-side Retina contact sheets, and Arc bundle/binary ground-truth queries.

Safety invariants:
- Strictly read-only on Arc user data and application bundles.
- Never reads or modifies the system clipboard (NSPasteboard.general).
- Uses ephemeral temporary directories for intermediate files and never leaves
  transient artifacts in the repository.
- Reports missing macOS Screen Recording or Accessibility permissions plainly
  without workarounds or permission bypasses.
"""

from __future__ import annotations

import argparse
from concurrent.futures import ThreadPoolExecutor
import ctypes
from dataclasses import asdict, dataclass
import json
import math
import os
from pathlib import Path
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import time
from typing import Any, Callable, Sequence
import zlib

try:
    from PIL import Image as _PILImage
    from PIL import ImageDraw as _PILImageDraw
    from PIL import ImageFont as _PILImageFont

    HAS_PIL = True
except Exception:
    _PILImage = None
    _PILImageDraw = None
    _PILImageFont = None
    HAS_PIL = False


SCREEN_RECORDING_ERROR = (
    "Screen Recording permission is required to capture windows or record video. "
    "Enable it for your terminal in System Settings > Privacy & Security > "
    "Screen & System Audio Recording."
)

ACCESSIBILITY_ERROR = (
    "Accessibility permission is required to inspect UI elements or send input events. "
    "Enable it for your terminal in System Settings > Privacy & Security > Accessibility."
)

KNOWN_BUNDLE_IDS: dict[str, tuple[str, ...]] = {
    "arc": ("company.thebrowser.Browser",),
    "riarc": ("com.riarc.browser",),
}

# macOS virtual keycodes (Carbon/HIToolbox Events.h)
KEYCODE_MAP: dict[str, int] = {
    "a": 0x00,
    "s": 0x01,
    "d": 0x02,
    "f": 0x03,
    "h": 0x04,
    "g": 0x05,
    "z": 0x06,
    "x": 0x07,
    "c": 0x08,
    "v": 0x09,
    "b": 0x0B,
    "q": 0x0C,
    "w": 0x0D,
    "e": 0x0E,
    "r": 0x0F,
    "y": 0x10,
    "t": 0x11,
    "1": 0x12,
    "2": 0x13,
    "3": 0x14,
    "4": 0x15,
    "6": 0x16,
    "5": 0x17,
    "=": 0x18,
    "9": 0x19,
    "7": 0x1A,
    "-": 0x1B,
    "8": 0x1C,
    "0": 0x1D,
    "]": 0x1E,
    "o": 0x1F,
    "u": 0x20,
    "[": 0x21,
    "i": 0x22,
    "p": 0x23,
    "return": 0x24,
    "enter": 0x24,
    "l": 0x25,
    "j": 0x26,
    "'": 0x27,
    "k": 0x28,
    ";": 0x29,
    "\\": 0x2A,
    ",": 0x2B,
    "/": 0x2C,
    "n": 0x2D,
    "m": 0x2E,
    ".": 0x2F,
    "tab": 0x30,
    "space": 0x31,
    "`": 0x32,
    "delete": 0x33,
    "backspace": 0x33,
    "escape": 0x35,
    "esc": 0x35,
    "forwarddelete": 0x75,
    "left": 0x7B,
    "right": 0x7C,
    "down": 0x7D,
    "up": 0x7E,
    "home": 0x73,
    "end": 0x77,
    "pageup": 0x74,
    "pagedown": 0x79,
    "f1": 0x7A,
    "f2": 0x78,
    "f3": 0x63,
    "f4": 0x76,
    "f5": 0x60,
    "f6": 0x61,
    "f7": 0x62,
    "f8": 0x64,
    "f9": 0x65,
    "f10": 0x6D,
    "f11": 0x67,
    "f12": 0x6F,
}

MODIFIER_FLAGS: dict[str, int] = {
    "shift": 0x00020000,
    "ctrl": 0x00040000,
    "control": 0x00040000,
    "opt": 0x00080000,
    "option": 0x00080000,
    "alt": 0x00080000,
    "cmd": 0x00100000,
    "command": 0x00100000,
}

VALID_STEP_ACTIONS = {
    "activate",
    "move",
    "hover",
    "click",
    "double_click",
    "right_click",
    "scroll",
    "key",
    "wait",
    "capture",
    "record_video",
}

INPUT_ACTIONS = {
    "activate",
    "move",
    "hover",
    "click",
    "double_click",
    "right_click",
    "scroll",
    "key",
}

CAPTURE_ACTIONS = {"capture", "record_video"}


class ProbeError(RuntimeError):
    """Typed domain error emitted by arc_parity_probe."""

    def __init__(self, message: str, *, kind: str = "runtime", exit_code: int = 1) -> None:
        super().__init__(message)
        self.kind = kind
        self.exit_code = exit_code


@dataclass(frozen=True)
class Rect:
    x: float
    y: float
    width: float
    height: float

    @property
    def right(self) -> float:
        return self.x + self.width

    @property
    def bottom(self) -> float:
        return self.y + self.height

    def intersects(self, other: "Rect") -> bool:
        return not (
            self.right <= other.x
            or other.right <= self.x
            or self.bottom <= other.y
            or other.bottom <= self.y
        )

    def to_dict(self) -> dict[str, float]:
        return {
            "x": round(self.x, 2),
            "y": round(self.y, 2),
            "width": round(self.width, 2),
            "height": round(self.height, 2),
        }


@dataclass(frozen=True)
class WindowInfo:
    window_id: int
    owner_name: str
    pid: int
    bundle_id: str
    title: str
    layer: int
    frame: Rect
    backing_scale: float
    is_onscreen: bool
    appearance: str

    def to_dict(self) -> dict[str, Any]:
        return {
            "window_id": self.window_id,
            "owner_name": self.owner_name,
            "pid": self.pid,
            "bundle_id": self.bundle_id,
            "title": self.title,
            "layer": self.layer,
            "frame": self.frame.to_dict(),
            "backing_scale": self.backing_scale,
            "pixel_size": {
                "width": int(round(self.frame.width * self.backing_scale)),
                "height": int(round(self.frame.height * self.backing_scale)),
            },
            "is_onscreen": self.is_onscreen,
            "appearance": self.appearance,
        }


@dataclass(frozen=True)
class RGBAImage:
    width: int
    height: int
    pixels: bytes  # Row-major RGBA, length == width * height * 4


@dataclass(frozen=True)
class FrameMotionMetric:
    frame_index: int
    time_ms: float
    pixel_delta: float
    step_delta: float
    changed_ratio: float
    bbox: dict[str, int] | None
    centroid_x: float | None
    centroid_y: float | None
    dx: float
    dy: float
    scale: float
    opacity_proxy: float

    def to_dict(self) -> dict[str, Any]:
        return asdict(self)


@dataclass(frozen=True)
class MotionAnalysisResult:
    fps: float
    total_frames: int
    active_start_frame: int | None
    active_end_frame: int | None
    duration_ms: float
    total_dx: float
    total_dy: float
    peak_dx: float
    peak_dy: float
    overshoot_dy: float
    overshoot_ratio: float
    min_scale: float
    max_scale: float
    settled_scale: float
    scale_overshoot: float
    min_opacity_proxy: float
    max_opacity_proxy: float
    peak_pixel_delta: float
    settled_pixel_delta: float
    frames: list[FrameMotionMetric]

    def to_dict(self) -> dict[str, Any]:
        return {
            "fps": round(self.fps, 3),
            "total_frames": self.total_frames,
            "active_start_frame": self.active_start_frame,
            "active_end_frame": self.active_end_frame,
            "duration_ms": round(self.duration_ms, 2),
            "total_dx": round(self.total_dx, 2),
            "total_dy": round(self.total_dy, 2),
            "peak_dx": round(self.peak_dx, 2),
            "peak_dy": round(self.peak_dy, 2),
            "overshoot_dy": round(self.overshoot_dy, 2),
            "overshoot_ratio": round(self.overshoot_ratio, 4),
            "min_scale": round(self.min_scale, 4),
            "max_scale": round(self.max_scale, 4),
            "settled_scale": round(self.settled_scale, 4),
            "scale_overshoot": round(self.scale_overshoot, 4),
            "min_opacity_proxy": round(self.min_opacity_proxy, 4),
            "max_opacity_proxy": round(self.max_opacity_proxy, 4),
            "peak_pixel_delta": round(self.peak_pixel_delta, 3),
            "settled_pixel_delta": round(self.settled_pixel_delta, 3),
            "frames": [frame.to_dict() for frame in self.frames],
        }


@dataclass(frozen=True)
class ComparisonSummary:
    arc_width: int
    arc_height: int
    riarc_width: int
    riarc_height: int
    size_match: bool
    width_delta: int
    height_delta: int
    overlap_width: int
    overlap_height: int
    mean_abs_diff: float
    rms_diff: float
    diff_pixel_count: int
    diff_pixel_ratio: float
    similarity_score: float
    pixel_threshold: int
    renderer: str = "unknown"

    def to_dict(self) -> dict[str, Any]:
        return {
            "arc_size": {"width": self.arc_width, "height": self.arc_height},
            "riarc_size": {"width": self.riarc_width, "height": self.riarc_height},
            "size_match": self.size_match,
            "size_delta": {"width": self.width_delta, "height": self.height_delta},
            "overlap_size": {"width": self.overlap_width, "height": self.overlap_height},
            "mean_abs_diff": round(self.mean_abs_diff, 3),
            "rms_diff": round(self.rms_diff, 3),
            "diff_pixel_count": self.diff_pixel_count,
            "diff_pixel_ratio": round(self.diff_pixel_ratio, 6),
            "similarity_score": round(self.similarity_score, 6),
            "pixel_threshold": self.pixel_threshold,
            "renderer": self.renderer,
        }


# ---------------------------------------------------------------------------
# Coordinate & region transforms
# ---------------------------------------------------------------------------


def parse_rect(spec: str) -> Rect:
    """Parse 'x,y,w,h' into a validated Rect."""
    parts = [part.strip() for part in spec.split(",")]
    if len(parts) != 4:
        raise ProbeError(
            f"Invalid rectangle '{spec}': expected 'x,y,w,h' with 4 comma-separated numbers.",
            kind="invalid_input",
        )
    try:
        x, y, width, height = (float(part) for part in parts)
    except ValueError as exc:
        raise ProbeError(
            f"Invalid rectangle '{spec}': all coordinates must be numeric.",
            kind="invalid_input",
        ) from exc
    if not all(math.isfinite(val) for val in (x, y, width, height)):
        raise ProbeError(
            f"Invalid rectangle '{spec}': coordinates must be finite numbers.",
            kind="invalid_input",
        )
    if width <= 0 or height <= 0:
        raise ProbeError(
            f"Invalid rectangle '{spec}': width and height must be positive.",
            kind="invalid_input",
        )
    return Rect(x=x, y=y, width=width, height=height)


def relative_point_to_screen(
    window_frame: Rect, rel_x: float, rel_y: float
) -> tuple[float, float]:
    """Convert window-relative logical coordinates into macOS global screen coordinates."""
    return (window_frame.x + rel_x, window_frame.y + rel_y)


def relative_rect_to_screen(window_frame: Rect, rel_rect: Rect) -> Rect:
    """Convert a window-relative logical rectangle into macOS global screen coordinates."""
    return Rect(
        x=window_frame.x + rel_rect.x,
        y=window_frame.y + rel_rect.y,
        width=rel_rect.width,
        height=rel_rect.height,
    )


def relative_rect_to_pixel_crop(
    crop: Rect,
    window_frame: Rect,
    backing_scale: float,
    image_width: int,
    image_height: int,
    *,
    coords: str = "points",
) -> tuple[int, int, int, int]:
    """Convert a crop rectangle into clamped integer pixel coordinates (x, y, w, h).

    When coords == 'points', uses the actual image-to-window scale ratio when available
    (falling back to backing_scale) so Retina captures remain pixel-exact.
    """
    if coords not in ("points", "pixels"):
        raise ProbeError(
            f"Invalid coords mode '{coords}': expected 'points' or 'pixels'.",
            kind="invalid_input",
        )
    if image_width <= 0 or image_height <= 0:
        raise ProbeError("Image dimensions must be positive.", kind="invalid_input")

    if coords == "points":
        scale_x = (
            image_width / window_frame.width
            if window_frame.width > 0
            else backing_scale
        )
        scale_y = (
            image_height / window_frame.height
            if window_frame.height > 0
            else backing_scale
        )
    else:
        scale_x = 1.0
        scale_y = 1.0

    px = int(round(crop.x * scale_x))
    py = int(round(crop.y * scale_y))
    pr = int(round((crop.x + crop.width) * scale_x))
    pb = int(round((crop.y + crop.height) * scale_y))

    px = max(0, min(px, image_width - 1))
    py = max(0, min(py, image_height - 1))
    pr = max(px + 1, min(pr, image_width))
    pb = max(py + 1, min(pb, image_height))
    return (px, py, pr - px, pb - py)


def resolve_named_region(region: str, window_frame: Rect) -> Rect:
    """Resolve a named UI region or explicit 'x,y,w,h' string to a global screen Rect."""
    normalized = region.strip().lower()
    if normalized == "full":
        return window_frame
    if normalized == "sidebar":
        sidebar_width = min(320.0, window_frame.width * 0.35)
        return Rect(window_frame.x, window_frame.y, sidebar_width, window_frame.height)
    if normalized == "toolbar":
        toolbar_height = min(72.0, window_frame.height * 0.15)
        return Rect(window_frame.x, window_frame.y, window_frame.width, toolbar_height)
    if normalized == "popover":
        return Rect(
            window_frame.x,
            window_frame.y,
            min(520.0, window_frame.width * 0.6),
            window_frame.height,
        )
    if normalized == "modal":
        inset_x = window_frame.width * 0.15
        inset_y = window_frame.height * 0.10
        return Rect(
            window_frame.x + inset_x,
            window_frame.y + inset_y,
            window_frame.width * 0.70,
            window_frame.height * 0.80,
        )
    rel_rect = parse_rect(region)
    return relative_rect_to_screen(window_frame, rel_rect)


# ---------------------------------------------------------------------------
# Pure-Python PNG codec, cropping, and bitmap text compositor
# ---------------------------------------------------------------------------

_PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"

# Compact 5x7 uppercase/ASCII bitmap glyphs for zero-dependency contact-sheet headers
_FONT_5X7: dict[str, tuple[str, ...]] = {
    " ": ("00000", "00000", "00000", "00000", "00000", "00000", "00000"),
    "-": ("00000", "00000", "00000", "11111", "00000", "00000", "00000"),
    ".": ("00000", "00000", "00000", "00000", "00000", "01100", "01100"),
    ":": ("00000", "01100", "01100", "00000", "01100", "01100", "00000"),
    "/": ("00001", "00010", "00100", "01000", "10000", "00000", "00000"),
    "%": ("11001", "11010", "00100", "01000", "10110", "00110", "00000"),
    "(": ("00010", "00100", "01000", "01000", "01000", "00100", "00010"),
    ")": ("01000", "00100", "00010", "00010", "00010", "00100", "01000"),
    "|": ("00100", "00100", "00100", "00100", "00100", "00100", "00100"),
    "+": ("00000", "00100", "00100", "11111", "00100", "00100", "00000"),
    "=": ("00000", "00000", "11111", "00000", "11111", "00000", "00000"),
    "0": ("01110", "10001", "10011", "10101", "11001", "10001", "01110"),
    "1": ("00100", "01100", "00100", "00100", "00100", "00100", "01110"),
    "2": ("01110", "10001", "00001", "00110", "01000", "10000", "11111"),
    "3": ("11110", "00001", "00001", "01110", "00001", "00001", "11110"),
    "4": ("00010", "00110", "01010", "10010", "11111", "00010", "00010"),
    "5": ("11111", "10000", "11110", "00001", "00001", "10001", "01110"),
    "6": ("01110", "10000", "11110", "10001", "10001", "10001", "01110"),
    "7": ("11111", "00001", "00010", "00100", "01000", "01000", "01000"),
    "8": ("01110", "10001", "10001", "01110", "10001", "10001", "01110"),
    "9": ("01110", "10001", "10001", "01111", "00001", "00001", "01110"),
    "A": ("01110", "10001", "10001", "11111", "10001", "10001", "10001"),
    "B": ("11110", "10001", "10001", "11110", "10001", "10001", "11110"),
    "C": ("01110", "10001", "10000", "10000", "10000", "10001", "01110"),
    "D": ("11100", "10010", "10001", "10001", "10001", "10010", "11100"),
    "E": ("11111", "10000", "10000", "11110", "10000", "10000", "11111"),
    "F": ("11111", "10000", "10000", "11110", "10000", "10000", "10000"),
    "G": ("01110", "10001", "10000", "10111", "10001", "10001", "01110"),
    "H": ("10001", "10001", "10001", "11111", "10001", "10001", "10001"),
    "I": ("01110", "00100", "00100", "00100", "00100", "00100", "01110"),
    "J": ("00111", "00010", "00010", "00010", "10010", "10010", "01100"),
    "K": ("10001", "10010", "10100", "11000", "10100", "10010", "10001"),
    "L": ("10000", "10000", "10000", "10000", "10000", "10000", "11111"),
    "M": ("10001", "11011", "10101", "10101", "10001", "10001", "10001"),
    "N": ("10001", "11001", "10101", "10011", "10001", "10001", "10001"),
    "O": ("01110", "10001", "10001", "10001", "10001", "10001", "01110"),
    "P": ("11110", "10001", "10001", "11110", "10000", "10000", "10000"),
    "Q": ("01110", "10001", "10001", "10001", "10101", "10010", "01101"),
    "R": ("11110", "10001", "10001", "11110", "10100", "10010", "10001"),
    "S": ("01111", "10000", "10000", "01110", "00001", "00001", "11110"),
    "T": ("11111", "00100", "00100", "00100", "00100", "00100", "00100"),
    "U": ("10001", "10001", "10001", "10001", "10001", "10001", "01110"),
    "V": ("10001", "10001", "10001", "10001", "10001", "01010", "00100"),
    "W": ("10001", "10001", "10001", "10101", "10101", "11011", "10001"),
    "X": ("10001", "10001", "01010", "00100", "01010", "10001", "10001"),
    "Y": ("10001", "10001", "01010", "00100", "00100", "00100", "00100"),
    "Z": ("11111", "00001", "00010", "00100", "01000", "10000", "11111"),
}


def read_png_dimensions(path: Path) -> tuple[int, int]:
    """Read (width, height) directly from a PNG IHDR chunk."""
    with path.open("rb") as handle:
        header = handle.read(24)
    if len(header) < 24 or header[:8] != _PNG_SIGNATURE or header[12:16] != b"IHDR":
        raise ProbeError(f"File is not a valid PNG image: {path}", kind="invalid_input")
    width, height = struct.unpack(">II", header[16:24])
    return (int(width), int(height))


def _paeth_predictor(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def _decode_png_pure_python(path: Path) -> RGBAImage | None:
    """Decode standard non-interlaced 8-bit PNG into RGBAImage, or return None if unsupported."""
    data = path.read_bytes()
    if len(data) < 33 or data[:8] != _PNG_SIGNATURE:
        raise ProbeError(f"File is not a valid PNG image: {path}", kind="invalid_input")

    offset = 8
    width = height = bit_depth = color_type = interlace = 0
    idat_chunks: list[bytes] = []
    while offset + 8 <= len(data):
        chunk_len, chunk_type = struct.unpack(">I4s", data[offset : offset + 8])
        chunk_start = offset + 8
        chunk_end = chunk_start + chunk_len
        chunk_data = data[chunk_start:chunk_end]
        offset = chunk_end + 4  # skip CRC
        if chunk_type == b"IHDR":
            width, height, bit_depth, color_type, _comp, _filt, interlace = struct.unpack(
                ">IIBBBBB", chunk_data[:13]
            )
        elif chunk_type == b"IDAT":
            idat_chunks.append(chunk_data)
        elif chunk_type == b"IEND":
            break

    if bit_depth != 8 or interlace != 0 or color_type not in (0, 2, 4, 6):
        return None

    channels = {0: 1, 2: 3, 4: 2, 6: 4}[color_type]
    raw = zlib.decompress(b"".join(idat_chunks))
    stride = width * channels
    prev_row = bytearray(stride)
    rgba = bytearray(width * height * 4)

    pos = 0
    out_pos = 0
    for _y in range(height):
        filter_type = raw[pos]
        pos += 1
        row = bytearray(raw[pos : pos + stride])
        pos += stride
        if filter_type == 1:
            for i in range(channels, stride):
                row[i] = (row[i] + row[i - channels]) & 0xFF
        elif filter_type == 2:
            for i in range(stride):
                row[i] = (row[i] + prev_row[i]) & 0xFF
        elif filter_type == 3:
            for i in range(stride):
                left = row[i - channels] if i >= channels else 0
                row[i] = (row[i] + ((left + prev_row[i]) >> 1)) & 0xFF
        elif filter_type == 4:
            for i in range(stride):
                left = row[i - channels] if i >= channels else 0
                up = prev_row[i]
                up_left = prev_row[i - channels] if i >= channels else 0
                row[i] = (row[i] + _paeth_predictor(left, up, up_left)) & 0xFF
        elif filter_type != 0:
            return None

        if color_type == 6:
            rgba[out_pos : out_pos + stride] = row
            out_pos += stride
        elif color_type == 2:
            for i in range(0, stride, 3):
                rgba[out_pos] = row[i]
                rgba[out_pos + 1] = row[i + 1]
                rgba[out_pos + 2] = row[i + 2]
                rgba[out_pos + 3] = 255
                out_pos += 4
        elif color_type == 0:
            for val in row:
                rgba[out_pos] = val
                rgba[out_pos + 1] = val
                rgba[out_pos + 2] = val
                rgba[out_pos + 3] = 255
                out_pos += 4
        elif color_type == 4:
            for i in range(0, stride, 2):
                val = row[i]
                rgba[out_pos] = val
                rgba[out_pos + 1] = val
                rgba[out_pos + 2] = val
                rgba[out_pos + 3] = row[i + 1]
                out_pos += 4
        prev_row = row

    return RGBAImage(width=width, height=height, pixels=bytes(rgba))


def decode_png_rgba(path: Path) -> RGBAImage:
    """Decode any PNG file to RGBAImage using PIL, ffmpeg, or pure-Python fallback."""
    if not path.is_file():
        raise ProbeError(f"Image file not found: {path}", kind="invalid_input")
    if HAS_PIL:
        with _PILImage.open(path) as img:
            converted = img.convert("RGBA")
            return RGBAImage(converted.width, converted.height, converted.tobytes())

    width, height = read_png_dimensions(path)
    ffmpeg_bin = shutil.which("ffmpeg")
    if ffmpeg_bin and (width * height > 250_000):
        res = subprocess.run(
            [
                ffmpeg_bin,
                "-v",
                "error",
                "-i",
                str(path),
                "-f",
                "rawvideo",
                "-pix_fmt",
                "rgba",
                "-",
            ],
            capture_output=True,
            check=False,
        )
        expected = width * height * 4
        if res.returncode == 0 and len(res.stdout) == expected:
            return RGBAImage(width=width, height=height, pixels=res.stdout)

    decoded = _decode_png_pure_python(path)
    if decoded is not None:
        return decoded

    if ffmpeg_bin:
        res = subprocess.run(
            [
                ffmpeg_bin,
                "-v",
                "error",
                "-i",
                str(path),
                "-f",
                "rawvideo",
                "-pix_fmt",
                "rgba",
                "-",
            ],
            capture_output=True,
            check=False,
        )
        expected = width * height * 4
        if res.returncode == 0 and len(res.stdout) == expected:
            return RGBAImage(width=width, height=height, pixels=res.stdout)

    raise ProbeError(
        f"Unsupported PNG encoding in {path} (install Pillow or ffmpeg to decode).",
        kind="runtime",
    )


def _png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def encode_png_rgba(image: RGBAImage, path: Path) -> None:
    """Write an RGBAImage as a lossless 8-bit RGBA PNG."""
    path.parent.mkdir(parents=True, exist_ok=True)
    if HAS_PIL:
        pil_img = _PILImage.frombytes("RGBA", (image.width, image.height), image.pixels)
        pil_img.save(path, format="PNG")
        return

    stride = image.width * 4
    rows = bytearray((stride + 1) * image.height)
    src = image.pixels
    dst_pos = 0
    src_pos = 0
    for _y in range(image.height):
        rows[dst_pos] = 0  # Filter type None
        rows[dst_pos + 1 : dst_pos + 1 + stride] = src[src_pos : src_pos + stride]
        dst_pos += stride + 1
        src_pos += stride

    ihdr = struct.pack(">IIBBBBB", image.width, image.height, 8, 6, 0, 0, 0)
    compressed = zlib.compress(bytes(rows), level=6)
    payload = (
        _PNG_SIGNATURE
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", compressed)
        + _png_chunk(b"IEND", b"")
    )
    path.write_bytes(payload)


def crop_rgba_image(image: RGBAImage, px: int, py: int, pw: int, ph: int) -> RGBAImage:
    """Crop an RGBAImage to integer pixel bounds (px, py, pw, ph)."""
    out = bytearray(pw * ph * 4)
    src_stride = image.width * 4
    dst_stride = pw * 4
    for row in range(ph):
        src_offset = (py + row) * src_stride + px * 4
        dst_offset = row * dst_stride
        out[dst_offset : dst_offset + dst_stride] = image.pixels[
            src_offset : src_offset + dst_stride
        ]
    return RGBAImage(width=pw, height=ph, pixels=bytes(out))


def _blit_rgba(
    canvas: bytearray,
    canvas_w: int,
    src: RGBAImage,
    dest_x: int,
    dest_y: int,
) -> None:
    src_stride = src.width * 4
    dst_stride = canvas_w * 4
    for row in range(src.height):
        dst_off = (dest_y + row) * dst_stride + dest_x * 4
        src_off = row * src_stride
        canvas[dst_off : dst_off + src_stride] = src.pixels[src_off : src_off + src_stride]


def _draw_bitmap_text(
    canvas: bytearray,
    canvas_w: int,
    canvas_h: int,
    text: str,
    x: int,
    y: int,
    color: tuple[int, int, int, int],
    *,
    scale: int = 2,
) -> None:
    r, g, b, a = color
    cursor_x = x
    for char in text.upper():
        glyph = _FONT_5X7.get(char, _FONT_5X7[" "])
        for gy, row_bits in enumerate(glyph):
            for gx, bit in enumerate(row_bits):
                if bit != "1":
                    continue
                for sy in range(scale):
                    py = y + gy * scale + sy
                    if py < 0 or py >= canvas_h:
                        continue
                    for sx in range(scale):
                        px = cursor_x + gx * scale + sx
                        if px < 0 or px >= canvas_w:
                            continue
                        off = (py * canvas_w + px) * 4
                        canvas[off] = r
                        canvas[off + 1] = g
                        canvas[off + 2] = b
                        canvas[off + 3] = a
        cursor_x += 6 * scale


# ---------------------------------------------------------------------------
# Side-by-side comparison and contact sheet generation
# ---------------------------------------------------------------------------


def compare_images(
    arc_img: RGBAImage,
    riarc_img: RGBAImage,
    *,
    pixel_threshold: int = 8,
) -> tuple[ComparisonSummary, RGBAImage]:
    """Compute dimension, pixel-delta, and similarity metrics plus a diff heatmap."""
    overlap_w = min(arc_img.width, riarc_img.width)
    overlap_h = min(arc_img.height, riarc_img.height)
    total_pixels = overlap_w * overlap_h
    if total_pixels == 0:
        raise ProbeError("Cannot compare empty images.", kind="invalid_input")

    abs_sum = 0
    sq_sum = 0
    diff_pixels = 0
    diff_buf = bytearray(overlap_w * overlap_h * 4)

    arc_px = arc_img.pixels
    ri_px = riarc_img.pixels
    arc_stride = arc_img.width * 4
    ri_stride = riarc_img.width * 4

    out_off = 0
    for y in range(overlap_h):
        a_off = y * arc_stride
        r_off = y * ri_stride
        for _x in range(overlap_w):
            dr = abs(arc_px[a_off] - ri_px[r_off])
            dg = abs(arc_px[a_off + 1] - ri_px[r_off + 1])
            db = abs(arc_px[a_off + 2] - ri_px[r_off + 2])
            channel_sum = dr + dg + db
            abs_sum += channel_sum
            sq_sum += dr * dr + dg * dg + db * db
            max_d = dr if dr >= dg and dr >= db else (dg if dg >= db else db)
            if max_d > pixel_threshold:
                diff_pixels += 1
                intensity = min(255, max_d * 3)
                diff_buf[out_off] = 255
                diff_buf[out_off + 1] = max(0, 220 - intensity)
                diff_buf[out_off + 2] = 60
                diff_buf[out_off + 3] = 255
            else:
                luma = (arc_px[a_off] + arc_px[a_off + 1] + arc_px[a_off + 2]) // 6
                diff_buf[out_off] = luma
                diff_buf[out_off + 1] = luma
                diff_buf[out_off + 2] = luma
                diff_buf[out_off + 3] = 255
            a_off += 4
            r_off += 4
            out_off += 4

    mean_abs = abs_sum / (total_pixels * 3.0)
    rms = math.sqrt(sq_sum / (total_pixels * 3.0))
    diff_ratio = diff_pixels / total_pixels
    size_match = (arc_img.width == riarc_img.width) and (arc_img.height == riarc_img.height)
    similarity = max(0.0, 1.0 - (mean_abs / 255.0))

    summary = ComparisonSummary(
        arc_width=arc_img.width,
        arc_height=arc_img.height,
        riarc_width=riarc_img.width,
        riarc_height=riarc_img.height,
        size_match=size_match,
        width_delta=riarc_img.width - arc_img.width,
        height_delta=riarc_img.height - arc_img.height,
        overlap_width=overlap_w,
        overlap_height=overlap_h,
        mean_abs_diff=mean_abs,
        rms_diff=rms,
        diff_pixel_count=diff_pixels,
        diff_pixel_ratio=diff_ratio,
        similarity_score=similarity,
        pixel_threshold=pixel_threshold,
    )
    return (summary, RGBAImage(overlap_w, overlap_h, bytes(diff_buf)))


def _compose_contact_sheet_appkit(
    arc_path: Path,
    riarc_path: Path,
    out_path: Path,
    summary: ComparisonSummary,
    label_arc: str,
    label_riarc: str,
) -> bool:
    """Render a native 2x Retina labeled contact sheet via macOS AppKit JXA."""
    osascript = shutil.which("osascript")
    if not osascript:
        return False

    header_h = 84
    divider_w = 4
    total_w = summary.arc_width + divider_w + summary.riarc_width
    total_h = header_h + max(summary.arc_height, summary.riarc_height)
    left_title = f"{label_arc} ({summary.arc_width}x{summary.arc_height})"
    right_title = f"{label_riarc} ({summary.riarc_width}x{summary.riarc_height})"
    stats_line = (
        f"mean_diff={summary.mean_abs_diff:.2f}  "
        f"diff={summary.diff_pixel_ratio * 100:.2f}%  "
        f"similarity={summary.similarity_score * 100:.2f}%  "
        f"size_match={str(summary.size_match).lower()}"
    )

    payload = json.dumps(
        {
            "arcPath": str(arc_path.resolve()),
            "riarcPath": str(riarc_path.resolve()),
            "outPath": str(out_path.resolve()),
            "totalW": total_w,
            "totalH": total_h,
            "headerH": header_h,
            "dividerW": divider_w,
            "arcW": summary.arc_width,
            "arcH": summary.arc_height,
            "riarcW": summary.riarc_width,
            "riarcH": summary.riarc_height,
            "leftTitle": left_title,
            "rightTitle": right_title,
            "statsLine": stats_line,
        }
    )

    jxa = f"""
ObjC.import("AppKit");
ObjC.import("Foundation");
const cfg = {payload};
const rep = $.NSBitmapImageRep.alloc
  .initWithBitmapDataPlanesPixelsWidePixelsHighBitsPerSampleSamplesPerPixelHasAlphaIsPlanarColorSpaceNameBytesPerRowBitsPerPixel(
    null, cfg.totalW, cfg.totalH, 8, 4, true, false, $.NSCalibratedRGBColorSpace, 0, 0
  );
const ctx = $.NSGraphicsContext.graphicsContextWithBitmapImageRep(rep);
$.NSGraphicsContext.saveGraphicsState;
$.NSGraphicsContext.setCurrentContext(ctx);

$.NSColor.colorWithSRGBRedGreenBlueAlpha(0.09, 0.10, 0.13, 1.0).setFill;
$.NSBezierPath.fillRect($.NSMakeRect(0, 0, cfg.totalW, cfg.totalH));

$.NSColor.colorWithSRGBRedGreenBlueAlpha(0.14, 0.16, 0.21, 1.0).setFill;
$.NSBezierPath.fillRect($.NSMakeRect(0, cfg.totalH - cfg.headerH, cfg.totalW, cfg.headerH));

$.NSColor.colorWithSRGBRedGreenBlueAlpha(0.32, 0.36, 0.44, 1.0).setFill;
$.NSBezierPath.fillRect($.NSMakeRect(cfg.arcW, 0, cfg.dividerW, cfg.totalH));

function drawExact(path, x, yTop, w, h) {{
  const img = $.NSImage.alloc.initWithContentsOfFile($(path));
  img.size = $.NSMakeSize(w, h);
  const yBottom = cfg.totalH - yTop - h;
  img.drawInRectFromRectOperationFraction(
    $.NSMakeRect(x, yBottom, w, h),
    $.NSZeroRect,
    $.NSCompositingOperationSourceOver,
    1.0
  );
}}

drawExact(cfg.arcPath, 0, cfg.headerH, cfg.arcW, cfg.arcH);
drawExact(cfg.riarcPath, cfg.arcW + cfg.dividerW, cfg.headerH, cfg.riarcW, cfg.riarcH);

const titleAttrs = $.NSMutableDictionary.dictionary;
titleAttrs.setObjectForKey($.NSFont.systemFontOfSizeWeight(24, $.NSFontWeightSemibold), $("NSFont"));
titleAttrs.setObjectForKey($.NSColor.whiteColor, $("NSColor"));

const subAttrs = $.NSMutableDictionary.dictionary;
subAttrs.setObjectForKey($.NSFont.monospacedSystemFontOfSizeWeight(16, $.NSFontWeightRegular), $("NSFont"));
subAttrs.setObjectForKey($.NSColor.colorWithSRGBRedGreenBlueAlpha(0.76, 0.81, 0.89, 1.0), $("NSColor"));

$(cfg.leftTitle).drawAtPointWithAttributes($.NSMakePoint(16, cfg.totalH - 36), titleAttrs);
$(cfg.rightTitle).drawAtPointWithAttributes($.NSMakePoint(cfg.arcW + cfg.dividerW + 16, cfg.totalH - 36), titleAttrs);
$(cfg.statsLine).drawAtPointWithAttributes($.NSMakePoint(16, cfg.totalH - 68), subAttrs);

$.NSGraphicsContext.restoreGraphicsState;
const png = rep.representationUsingTypeProperties($.NSBitmapImageFileTypePNG, $({{}}));
png.writeToFileAtomically($(cfg.outPath), true);
"OK";
"""
    out_path.parent.mkdir(parents=True, exist_ok=True)
    res = subprocess.run(
        [osascript, "-l", "JavaScript", "-e", jxa],
        capture_output=True,
        text=True,
        check=False,
    )
    return res.returncode == 0 and out_path.is_file()


def _compose_contact_sheet_python(
    arc_img: RGBAImage,
    riarc_img: RGBAImage,
    out_path: Path,
    summary: ComparisonSummary,
    label_arc: str,
    label_riarc: str,
) -> None:
    """Render a side-by-side 2x Retina contact sheet in pure Python."""
    header_h = 64
    divider_w = 4
    total_w = arc_img.width + divider_w + riarc_img.width
    total_h = header_h + max(arc_img.height, riarc_img.height)

    canvas = bytearray(total_w * total_h * 4)
    bg = bytes((23, 26, 33, 255))
    header_bg = bytes((36, 41, 54, 255))
    divider_bg = bytes((82, 92, 112, 255))

    row_header = header_bg * total_w
    row_bg = bg * total_w
    stride = total_w * 4
    for y in range(total_h):
        off = y * stride
        canvas[off : off + stride] = row_header if y < header_h else row_bg

    for y in range(total_h):
        off = (y * total_w + arc_img.width) * 4
        canvas[off : off + divider_w * 4] = divider_bg * divider_w

    _blit_rgba(canvas, total_w, arc_img, 0, header_h)
    _blit_rgba(canvas, total_w, riarc_img, arc_img.width + divider_w, header_h)

    white = (245, 248, 255, 255)
    muted = (190, 204, 224, 255)
    left_title = f"{label_arc} ({arc_img.width}x{arc_img.height})"
    right_title = f"{label_riarc} ({riarc_img.width}x{riarc_img.height})"
    stats = (
        f"DIFF {summary.diff_pixel_ratio * 100:.2f}% | "
        f"MEAN {summary.mean_abs_diff:.2f} | "
        f"SIM {summary.similarity_score * 100:.1f}%"
    )
    _draw_bitmap_text(canvas, total_w, total_h, left_title, 12, 10, white, scale=2)
    _draw_bitmap_text(
        canvas, total_w, total_h, right_title, arc_img.width + divider_w + 12, 10, white, scale=2
    )
    _draw_bitmap_text(canvas, total_w, total_h, stats, 12, 36, muted, scale=2)

    encode_png_rgba(RGBAImage(total_w, total_h, bytes(canvas)), out_path)


def compose_contact_sheet(
    arc_path: Path,
    riarc_path: Path,
    out_path: Path,
    *,
    label_arc: str = "Arc",
    label_riarc: str = "RiArc",
    pixel_threshold: int = 8,
    diff_out: Path | None = None,
    renderer: str = "auto",
) -> ComparisonSummary:
    """Compare two PNGs and write a labeled side-by-side 2x Retina contact sheet."""
    arc_img = decode_png_rgba(arc_path)
    riarc_img = decode_png_rgba(riarc_path)
    summary, diff_img = compare_images(arc_img, riarc_img, pixel_threshold=pixel_threshold)

    if diff_out is not None:
        encode_png_rgba(diff_img, diff_out)

    used_renderer = "python"
    if renderer in ("auto", "pil") and HAS_PIL:
        header_h = 64
        divider_w = 4
        total_w = arc_img.width + divider_w + riarc_img.width
        total_h = header_h + max(arc_img.height, riarc_img.height)
        sheet = _PILImage.new("RGBA", (total_w, total_h), (23, 26, 33, 255))
        draw = _PILImageDraw.Draw(sheet)
        draw.rectangle([0, 0, total_w, header_h], fill=(36, 41, 54, 255))
        draw.rectangle([arc_img.width, 0, arc_img.width + divider_w, total_h], fill=(82, 92, 112, 255))
        sheet.paste(_PILImage.frombytes("RGBA", (arc_img.width, arc_img.height), arc_img.pixels), (0, header_h))
        sheet.paste(
            _PILImage.frombytes("RGBA", (riarc_img.width, riarc_img.height), riarc_img.pixels),
            (arc_img.width + divider_w, header_h),
        )
        font = _PILImageFont.load_default()
        draw.text((12, 10), f"{label_arc} ({arc_img.width}x{arc_img.height})", fill=(245, 248, 255, 255), font=font)
        draw.text(
            (arc_img.width + divider_w + 12, 10),
            f"{label_riarc} ({riarc_img.width}x{riarc_img.height})",
            fill=(245, 248, 255, 255),
            font=font,
        )
        draw.text(
            (12, 34),
            f"mean_diff={summary.mean_abs_diff:.2f}  diff={summary.diff_pixel_ratio * 100:.2f}%  "
            f"similarity={summary.similarity_score * 100:.2f}%",
            fill=(190, 204, 224, 255),
            font=font,
        )
        out_path.parent.mkdir(parents=True, exist_ok=True)
        sheet.save(out_path, format="PNG")
        used_renderer = "pil"
    elif renderer in ("auto", "appkit") and sys.platform == "darwin":
        if _compose_contact_sheet_appkit(arc_path, riarc_path, out_path, summary, label_arc, label_riarc):
            used_renderer = "appkit"
        else:
            _compose_contact_sheet_python(arc_img, riarc_img, out_path, summary, label_arc, label_riarc)
            used_renderer = "python"
    else:
        _compose_contact_sheet_python(arc_img, riarc_img, out_path, summary, label_arc, label_riarc)
        used_renderer = "python"

    return ComparisonSummary(
        arc_width=summary.arc_width,
        arc_height=summary.arc_height,
        riarc_width=summary.riarc_width,
        riarc_height=summary.riarc_height,
        size_match=summary.size_match,
        width_delta=summary.width_delta,
        height_delta=summary.height_delta,
        overlap_width=summary.overlap_width,
        overlap_height=summary.overlap_height,
        mean_abs_diff=summary.mean_abs_diff,
        rms_diff=summary.rms_diff,
        diff_pixel_count=summary.diff_pixel_count,
        diff_pixel_ratio=summary.diff_pixel_ratio,
        similarity_score=summary.similarity_score,
        pixel_threshold=summary.pixel_threshold,
        renderer=used_renderer,
    )


# ---------------------------------------------------------------------------
# Motion curve analysis (ROI bounding box, delta, Y-translation, scale, opacity)
# ---------------------------------------------------------------------------


def extract_frame_metrics_from_rgba(
    frames: Sequence[RGBAImage],
    *,
    fps: float,
    pixel_threshold: float = 12.0,
) -> list[FrameMotionMetric]:
    """Extract per-frame pixel deltas, bounding boxes, translation, scale, and opacity."""
    if not frames:
        raise ProbeError("No frames provided for motion analysis.", kind="invalid_input")
    if fps <= 0:
        raise ProbeError("FPS must be positive.", kind="invalid_input")

    base = frames[0]
    width, height = base.width, base.height
    total_pixels = width * height
    if total_pixels == 0:
        raise ProbeError("Frame dimensions must be positive.", kind="invalid_input")

    raw_records: list[dict[str, Any]] = []
    base_px = base.pixels
    prev_px = base_px

    for idx, frame in enumerate(frames):
        if frame.width != width or frame.height != height:
            raise ProbeError(
                f"Frame {idx} dimensions ({frame.width}x{frame.height}) do not match baseline ({width}x{height}).",
                kind="invalid_input",
            )
        cur_px = frame.pixels
        base_diff_sum = 0
        step_diff_sum = 0
        changed_count = 0
        changed_diff_sum = 0
        min_x = width
        min_y = height
        max_x = -1
        max_y = -1
        sum_x = 0
        sum_y = 0

        off = 0
        for y in range(height):
            for x in range(width):
                dr0 = abs(cur_px[off] - base_px[off])
                dg0 = abs(cur_px[off + 1] - base_px[off + 1])
                db0 = abs(cur_px[off + 2] - base_px[off + 2])
                base_diff_sum += dr0 + dg0 + db0
                max_d0 = dr0 if dr0 >= dg0 and dr0 >= db0 else (dg0 if dg0 >= db0 else db0)
                if max_d0 > pixel_threshold:
                    changed_count += 1
                    changed_diff_sum += (dr0 + dg0 + db0)
                    if x < min_x:
                        min_x = x
                    if y < min_y:
                        min_y = y
                    if x > max_x:
                        max_x = x
                    if y > max_y:
                        max_y = y
                    sum_x += x
                    sum_y += y

                if idx > 0:
                    drs = abs(cur_px[off] - prev_px[off])
                    dgs = abs(cur_px[off + 1] - prev_px[off + 1])
                    dbs = abs(cur_px[off + 2] - prev_px[off + 2])
                    step_diff_sum += drs + dgs + dbs

                off += 4

        bbox = (
            {
                "x": min_x,
                "y": min_y,
                "width": max_x - min_x + 1,
                "height": max_y - min_y + 1,
            }
            if changed_count > 0
            else None
        )
        centroid_x = (sum_x / changed_count) if changed_count > 0 else None
        centroid_y = (sum_y / changed_count) if changed_count > 0 else None
        mean_changed_delta = (
            changed_diff_sum / (changed_count * 3.0) if changed_count > 0 else 0.0
        )

        raw_records.append(
            {
                "frame_index": idx,
                "time_ms": (idx * 1000.0) / fps,
                "pixel_delta": base_diff_sum / (total_pixels * 3.0),
                "step_delta": (step_diff_sum / (total_pixels * 3.0)) if idx > 0 else 0.0,
                "changed_ratio": changed_count / total_pixels,
                "bbox": bbox,
                "centroid_x": centroid_x,
                "centroid_y": centroid_y,
                "mean_changed_delta": mean_changed_delta,
            }
        )
        prev_px = cur_px

    active_records = [rec for rec in raw_records if rec["bbox"] is not None]
    ref_record = active_records[0] if active_records else None
    settled_record = active_records[-1] if active_records else None
    peak_changed_delta = max(
        (rec["mean_changed_delta"] for rec in active_records),
        default=0.0,
    )
    opacity_denom = (
        settled_record["mean_changed_delta"]
        if settled_record and settled_record["mean_changed_delta"] > 1e-6
        else peak_changed_delta
    )

    ref_cx = ref_record["centroid_x"] if ref_record else None
    ref_cy = ref_record["centroid_y"] if ref_record else None
    ref_w = settled_record["bbox"]["width"] if settled_record else 1.0
    ref_h = settled_record["bbox"]["height"] if settled_record else 1.0

    metrics: list[FrameMotionMetric] = []
    for rec in raw_records:
        if rec["bbox"] is not None and ref_cx is not None and ref_cy is not None:
            dx = rec["centroid_x"] - ref_cx
            dy = rec["centroid_y"] - ref_cy
            scale_w = rec["bbox"]["width"] / max(1.0, float(ref_w))
            scale_h = rec["bbox"]["height"] / max(1.0, float(ref_h))
            scale = math.sqrt(scale_w * scale_h)
            opacity = (
                min(1.0, rec["mean_changed_delta"] / opacity_denom)
                if opacity_denom > 1e-6
                else 0.0
            )
        else:
            dx = 0.0
            dy = 0.0
            scale = 0.0
            opacity = 0.0

        metrics.append(
            FrameMotionMetric(
                frame_index=rec["frame_index"],
                time_ms=round(rec["time_ms"], 3),
                pixel_delta=round(rec["pixel_delta"], 4),
                step_delta=round(rec["step_delta"], 4),
                changed_ratio=round(rec["changed_ratio"], 6),
                bbox=rec["bbox"],
                centroid_x=round(rec["centroid_x"], 3) if rec["centroid_x"] is not None else None,
                centroid_y=round(rec["centroid_y"], 3) if rec["centroid_y"] is not None else None,
                dx=round(dx, 3),
                dy=round(dy, 3),
                scale=round(scale, 4),
                opacity_proxy=round(opacity, 4),
            )
        )
    return metrics


def summarize_motion_curve(
    metrics: Sequence[FrameMotionMetric],
    *,
    fps: float,
    motion_delta_threshold: float = 0.5,
    step_settle_threshold: float = 0.25,
) -> MotionAnalysisResult:
    """Summarize active duration, net translation, spring overshoot, scale, and opacity."""
    if not metrics:
        raise ProbeError("Motion metric sequence cannot be empty.", kind="invalid_input")
    if fps <= 0:
        raise ProbeError("FPS must be positive.", kind="invalid_input")

    active_indices = [
        m.frame_index
        for m in metrics
        if m.pixel_delta >= motion_delta_threshold or m.step_delta >= step_settle_threshold
    ]
    moving_indices = [m.frame_index for m in metrics if m.step_delta >= step_settle_threshold]

    if active_indices:
        start_frame = active_indices[0]
        end_frame = moving_indices[-1] if moving_indices else active_indices[-1]
        if end_frame < start_frame:
            end_frame = active_indices[-1]
        duration_ms = ((end_frame - start_frame) * 1000.0) / fps
    else:
        start_frame = None
        end_frame = None
        duration_ms = 0.0

    settled = metrics[end_frame] if end_frame is not None else metrics[-1]
    total_dx = settled.dx
    total_dy = settled.dy

    # Find extreme displacement along the motion direction (or largest magnitude overall).
    peak_dx = max(metrics, key=lambda m: abs(m.dx)).dx
    if total_dy > 0:
        peak_dy = max(m.dy for m in metrics)
        overshoot_dy = max(0.0, peak_dy - total_dy)
    elif total_dy < 0:
        peak_dy = min(m.dy for m in metrics)
        overshoot_dy = max(0.0, total_dy - peak_dy)
    else:
        peak_dy = max(metrics, key=lambda m: abs(m.dy)).dy
        overshoot_dy = abs(peak_dy)

    overshoot_ratio = (
        overshoot_dy / abs(total_dy) if abs(total_dy) > 1e-6 else 0.0
    )

    nonzero_scales = [m.scale for m in metrics if m.scale > 0.0]
    min_scale = min(nonzero_scales) if nonzero_scales else 0.0
    max_scale = max(nonzero_scales) if nonzero_scales else 0.0
    settled_scale = settled.scale
    scale_overshoot = max(0.0, max_scale - settled_scale) if settled_scale > 0 else 0.0

    opacities = [m.opacity_proxy for m in metrics if m.frame_index >= (start_frame or 0)]
    min_opacity = min(opacities) if opacities else 0.0
    max_opacity = max(opacities) if opacities else 0.0

    return MotionAnalysisResult(
        fps=fps,
        total_frames=len(metrics),
        active_start_frame=start_frame,
        active_end_frame=end_frame,
        duration_ms=duration_ms,
        total_dx=total_dx,
        total_dy=total_dy,
        peak_dx=peak_dx,
        peak_dy=peak_dy,
        overshoot_dy=overshoot_dy,
        overshoot_ratio=overshoot_ratio,
        min_scale=min_scale,
        max_scale=max_scale,
        settled_scale=settled_scale,
        scale_overshoot=scale_overshoot,
        min_opacity_proxy=min_opacity,
        max_opacity_proxy=max_opacity,
        peak_pixel_delta=max(m.pixel_delta for m in metrics),
        settled_pixel_delta=settled.pixel_delta,
        frames=list(metrics),
    )


def format_motion_markdown(result: MotionAnalysisResult) -> str:
    """Format a MotionAnalysisResult as a compact Markdown summary and per-frame table."""
    lines = [
        "### Motion Summary",
        "",
        f"- FPS: {result.fps:.2f} ({result.total_frames} frames)",
        f"- Active window: frames {result.active_start_frame}..{result.active_end_frame} ({result.duration_ms:.1f} ms)",
        f"- Translation: dx={result.total_dx:.2f}px, dy={result.total_dy:.2f}px (peak_dy={result.peak_dy:.2f}px, overshoot={result.overshoot_dy:.2f}px / {result.overshoot_ratio * 100:.1f}%)",
        f"- Scale: min={result.min_scale:.3f}, max={result.max_scale:.3f}, settled={result.settled_scale:.3f}, overshoot={result.scale_overshoot:.3f}",
        f"- Opacity proxy: {result.min_opacity_proxy:.3f}..{result.max_opacity_proxy:.3f}",
        "",
        "| Frame | Time (ms) | Pixel Delta | Step Delta | Changed % | dx | dy | Scale | Opacity | BBox |",
        "| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :--- |",
    ]
    for frame in result.frames:
        bbox_str = (
            f"{frame.bbox['x']},{frame.bbox['y']},{frame.bbox['width']}x{frame.bbox['height']}"
            if frame.bbox
            else "-"
        )
        lines.append(
            f"| {frame.frame_index} | {frame.time_ms:.1f} | {frame.pixel_delta:.2f} | "
            f"{frame.step_delta:.2f} | {frame.changed_ratio * 100:.1f}% | "
            f"{frame.dx:.2f} | {frame.dy:.2f} | {frame.scale:.3f} | "
            f"{frame.opacity_proxy:.3f} | {bbox_str} |"
        )
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------------------
# macOS CoreGraphics / CoreFoundation / ApplicationServices bridge
# ---------------------------------------------------------------------------


class _CGPoint(ctypes.Structure):
    _fields_ = [("x", ctypes.c_double), ("y", ctypes.c_double)]


class _CGSize(ctypes.Structure):
    _fields_ = [("width", ctypes.c_double), ("height", ctypes.c_double)]


class MacOSBridge:
    """macOS system adapter for TCC checks, window inspection, AX dumps, capture, and input."""

    def __init__(self) -> None:
        self._cf: ctypes.CDLL | None = None
        self._cg: ctypes.CDLL | None = None
        self._ax: ctypes.CDLL | None = None

    def _load_frameworks(self) -> tuple[ctypes.CDLL, ctypes.CDLL, ctypes.CDLL]:
        if sys.platform != "darwin":
            raise ProbeError("This subcommand requires macOS.", kind="runtime")
        if self._cf is None:
            cf = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
            cg = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
            ax = ctypes.CDLL(
                "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices"
            )

            cg.CGPreflightScreenCaptureAccess.restype = ctypes.c_bool
            cg.CGEventCreateMouseEvent.argtypes = [
                ctypes.c_void_p,
                ctypes.c_uint32,
                _CGPoint,
                ctypes.c_uint32,
            ]
            cg.CGEventCreateMouseEvent.restype = ctypes.c_void_p
            cg.CGEventCreateKeyboardEvent.argtypes = [
                ctypes.c_void_p,
                ctypes.c_uint16,
                ctypes.c_bool,
            ]
            cg.CGEventCreateKeyboardEvent.restype = ctypes.c_void_p
            cg.CGEventCreateScrollWheelEvent2.argtypes = [
                ctypes.c_void_p,
                ctypes.c_uint32,
                ctypes.c_uint32,
                ctypes.c_int32,
                ctypes.c_int32,
                ctypes.c_int32,
            ]
            cg.CGEventCreateScrollWheelEvent2.restype = ctypes.c_void_p
            cg.CGEventSetIntegerValueField.argtypes = [
                ctypes.c_void_p,
                ctypes.c_uint32,
                ctypes.c_int64,
            ]
            cg.CGEventSetIntegerValueField.restype = None
            cg.CGEventSetFlags.argtypes = [ctypes.c_void_p, ctypes.c_uint64]
            cg.CGEventSetFlags.restype = None
            cg.CGEventPost.argtypes = [ctypes.c_uint32, ctypes.c_void_p]
            cg.CGEventPost.restype = None

            ax.AXIsProcessTrusted.restype = ctypes.c_bool
            ax.AXUIElementCreateApplication.argtypes = [ctypes.c_int32]
            ax.AXUIElementCreateApplication.restype = ctypes.c_void_p
            ax.AXUIElementCopyAttributeValue.argtypes = [
                ctypes.c_void_p,
                ctypes.c_void_p,
                ctypes.POINTER(ctypes.c_void_p),
            ]
            ax.AXUIElementCopyAttributeValue.restype = ctypes.c_int32
            ax.AXUIElementGetTypeID.restype = ctypes.c_ulong
            ax.AXValueGetTypeID.restype = ctypes.c_ulong
            ax.AXValueGetValue.argtypes = [
                ctypes.c_void_p,
                ctypes.c_int32,
                ctypes.c_void_p,
            ]
            ax.AXValueGetValue.restype = ctypes.c_bool

            cf.CFRelease.argtypes = [ctypes.c_void_p]
            cf.CFRelease.restype = None
            cf.CFGetTypeID.argtypes = [ctypes.c_void_p]
            cf.CFGetTypeID.restype = ctypes.c_ulong
            cf.CFStringCreateWithCString.argtypes = [
                ctypes.c_void_p,
                ctypes.c_char_p,
                ctypes.c_uint32,
            ]
            cf.CFStringCreateWithCString.restype = ctypes.c_void_p
            cf.CFStringGetCString.argtypes = [
                ctypes.c_void_p,
                ctypes.c_char_p,
                ctypes.c_long,
                ctypes.c_uint32,
            ]
            cf.CFStringGetCString.restype = ctypes.c_bool
            cf.CFStringGetTypeID.restype = ctypes.c_ulong
            cf.CFArrayGetTypeID.restype = ctypes.c_ulong
            cf.CFArrayGetCount.argtypes = [ctypes.c_void_p]
            cf.CFArrayGetCount.restype = ctypes.c_long
            cf.CFArrayGetValueAtIndex.argtypes = [ctypes.c_void_p, ctypes.c_long]
            cf.CFArrayGetValueAtIndex.restype = ctypes.c_void_p
            cf.CFBooleanGetTypeID.restype = ctypes.c_ulong
            cf.CFBooleanGetValue.argtypes = [ctypes.c_void_p]
            cf.CFBooleanGetValue.restype = ctypes.c_bool
            cf.CFNumberGetTypeID.restype = ctypes.c_ulong
            cf.CFNumberGetValue.argtypes = [
                ctypes.c_void_p,
                ctypes.c_int32,
                ctypes.c_void_p,
            ]
            cf.CFNumberGetValue.restype = ctypes.c_bool

            self._cf, self._cg, self._ax = cf, cg, ax
        return (self._cf, self._cg, self._ax)

    def has_screen_recording_permission(self) -> bool:
        _, cg, _ = self._load_frameworks()
        return bool(cg.CGPreflightScreenCaptureAccess())

    def has_accessibility_permission(self) -> bool:
        _, _, ax = self._load_frameworks()
        return bool(ax.AXIsProcessTrusted())

    def require_screen_recording(self) -> None:
        if not self.has_screen_recording_permission():
            raise ProbeError(SCREEN_RECORDING_ERROR, kind="permission", exit_code=2)

    def require_accessibility(self) -> None:
        if not self.has_accessibility_permission():
            raise ProbeError(ACCESSIBILITY_ERROR, kind="permission", exit_code=2)

    def discover_app_windows(
        self, app_name: str, *, include_overlays: bool = False
    ) -> dict[str, Any]:
        """Discover running application metadata and on-screen windows via CoreGraphics + AppKit."""
        osascript = shutil.which("osascript")
        if not osascript:
            raise ProbeError("osascript is required on macOS.", kind="missing_tool")

        target_lower = app_name.strip().lower()
        bundle_hints = list(KNOWN_BUNDLE_IDS.get(target_lower, ()))
        cfg = json.dumps(
            {
                "target": app_name.strip(),
                "targetLower": target_lower,
                "bundleHints": bundle_hints,
                "includeOverlays": include_overlays,
            }
        )
        jxa = f"""
ObjC.import("CoreGraphics");
ObjC.import("AppKit");
ObjC.import("Foundation");
const cfg = {cfg};

const defaults = $.NSUserDefaults.standardUserDefaults;
const globalStyle = ObjC.unwrap(defaults.stringForKey($("AppleInterfaceStyle"))) || "Light";
const globalAppearance = globalStyle.toLowerCase() === "dark" ? "dark" : "light";

const screens = ObjC.unwrap($.NSScreen.screens).map(s => {{
  const f = s.frame;
  return {{
    x: f.origin.x,
    y: f.origin.y,
    width: f.size.width,
    height: f.size.height,
    scale: s.backingScaleFactor
  }};
}});
const mainScreenH = screens.length > 0 ? screens[0].height : 0;

function scaleForRect(b) {{
  const cx = b.X + b.Width / 2;
  const cyAppKit = mainScreenH - (b.Y + b.Height / 2);
  for (const s of screens) {{
    if (cx >= s.x && cx <= s.x + s.width && cyAppKit >= s.y && cyAppKit <= s.y + s.height) {{
      return s.scale;
    }}
  }}
  return screens.length > 0 ? screens[0].scale : 2.0;
}}

const running = ObjC.unwrap($.NSWorkspace.sharedWorkspace.runningApplications);
const matchedApps = [];
for (const app of running) {{
  const locName = ObjC.unwrap(app.localizedName) || "";
  const bid = ObjC.unwrap(app.bundleIdentifier) || "";
  const url = app.bundleURL ? ObjC.unwrap(app.bundleURL.path) : "";
  const locLower = locName.toLowerCase();
  const bidLower = bid.toLowerCase();
  const matched =
    locLower === cfg.targetLower ||
    bidLower === cfg.targetLower ||
    cfg.bundleHints.some(h => h.toLowerCase() === bidLower) ||
    (url && url.toLowerCase().endsWith("/" + cfg.targetLower + ".app"));
  if (matched) {{
    let appearance = globalAppearance;
    if (bid) {{
      const appDefaults = $.NSUserDefaults.alloc.initWithSuiteName($(bid));
      const reqAqua = appDefaults.objectForKey($("NSRequiresAquaSystemAppearance"));
      if (reqAqua && ObjC.unwrap(reqAqua) === true) {{
        appearance = "light";
      }}
    }}
    matchedApps.push({{
      pid: app.processIdentifier,
      name: locName,
      bundle_id: bid,
      bundle_path: url,
      is_active: app.active,
      appearance: appearance
    }});
  }}
}}

const pidMap = {{}};
for (const a of matchedApps) {{
  pidMap[a.pid] = a;
}}

const opts = $.kCGWindowListOptionOnScreenOnly | $.kCGWindowListExcludeDesktopElements;
const rawList = ObjC.deepUnwrap(ObjC.castRefToObject($.CGWindowListCopyWindowInfo(opts, $.kCGNullWindowID))) || [];

const windows = [];
for (const w of rawList) {{
  const pid = w.kCGWindowOwnerPID;
  const owner = w.kCGWindowOwnerName || "";
  let appMeta = pidMap[pid];
  if (!appMeta && owner.toLowerCase() === cfg.targetLower) {{
    appMeta = {{
      pid: pid,
      name: owner,
      bundle_id: "",
      bundle_path: "",
      is_active: false,
      appearance: globalAppearance
    }};
    matchedApps.push(appMeta);
    pidMap[pid] = appMeta;
  }}
  if (!appMeta) continue;
  const layer = w.kCGWindowLayer || 0;
  if (!cfg.includeOverlays && layer !== 0) continue;
  const b = w.kCGWindowBounds || {{X: 0, Y: 0, Width: 0, Height: 0}};
  if (b.Width < 20 || b.Height < 20) continue;
  windows.push({{
    window_id: w.kCGWindowNumber,
    owner_name: owner || appMeta.name,
    pid: pid,
    bundle_id: appMeta.bundle_id,
    title: w.kCGWindowName || "",
    layer: layer,
    frame: {{x: b.X, y: b.Y, width: b.Width, height: b.Height}},
    backing_scale: scaleForRect(b),
    is_onscreen: Boolean(w.kCGWindowIsOnscreen),
    appearance: appMeta.appearance
  }});
}}

windows.sort((a, b) => {{
  if (a.layer !== b.layer) return a.layer - b.layer;
  return (b.frame.width * b.frame.height) - (a.frame.width * a.frame.height);
}});

JSON.stringify({{
  query: cfg.target,
  global_appearance: globalAppearance,
  apps: matchedApps,
  windows: windows
}});
"""
        res = subprocess.run(
            [osascript, "-l", "JavaScript", "-e", jxa],
            capture_output=True,
            text=True,
            check=False,
        )
        if res.returncode != 0:
            raise ProbeError(
                f"Failed to query running windows for '{app_name}': {res.stderr.strip()}",
                kind="runtime",
            )
        return json.loads(res.stdout.strip())

    def activate_app(self, pid: int) -> None:
        osascript = shutil.which("osascript")
        if not osascript:
            raise ProbeError("osascript is required on macOS.", kind="missing_tool")
        jxa = (
            'ObjC.import("AppKit");'
            f"const app = $.NSRunningApplication.runningApplicationWithProcessIdentifier({int(pid)});"
            "if (app) { app.activateWithOptions($.NSApplicationActivateIgnoringOtherApps); }"
        )
        subprocess.run([osascript, "-l", "JavaScript", "-e", jxa], check=False, capture_output=True)

    def _cf_string(self, text: str) -> int:
        cf, _, _ = self._load_frameworks()
        return int(cf.CFStringCreateWithCString(None, text.encode("utf-8"), 0x08000100))

    def _cf_to_py(self, ref: int) -> Any:
        if not ref:
            return None
        cf, _, ax = self._load_frameworks()
        type_id = cf.CFGetTypeID(ref)
        if type_id == cf.CFStringGetTypeID():
            buf = ctypes.create_string_buffer(2048)
            if cf.CFStringGetCString(ref, buf, len(buf), 0x08000100):
                return buf.value.decode("utf-8", errors="replace")
            return ""
        if type_id == cf.CFBooleanGetTypeID():
            return bool(cf.CFBooleanGetValue(ref))
        if type_id == cf.CFNumberGetTypeID():
            val = ctypes.c_double()
            if cf.CFNumberGetValue(ref, 13, ctypes.byref(val)):  # kCFNumberDoubleType
                return val.value
            return None
        if type_id == ax.AXValueGetTypeID():
            pt = _CGPoint()
            if ax.AXValueGetValue(ref, 1, ctypes.byref(pt)):  # kAXValueCGPointType
                return {"x": pt.x, "y": pt.y}
            sz = _CGSize()
            if ax.AXValueGetValue(ref, 2, ctypes.byref(sz)):  # kAXValueCGSizeType
                return {"width": sz.width, "height": sz.height}
        return None

    def _ax_copy_attr(self, element: int, attr_name: str) -> int | None:
        cf, _, ax = self._load_frameworks()
        cf_attr = self._cf_string(attr_name)
        out = ctypes.c_void_p()
        try:
            err = ax.AXUIElementCopyAttributeValue(element, cf_attr, ctypes.byref(out))
            if err != 0 or not out.value:
                return None
            return int(out.value)
        finally:
            cf.CFRelease(cf_attr)

    def dump_ax_tree(
        self,
        pid: int,
        window_frame: Rect,
        *,
        region_rect: Rect | None = None,
        max_depth: int = 6,
        max_nodes: int = 250,
    ) -> list[dict[str, Any]]:
        """Dump Accessibility hierarchy for a running process, filtered by screen region."""
        self.require_accessibility()
        cf, _, ax = self._load_frameworks()
        app_el = ax.AXUIElementCreateApplication(int(pid))
        if not app_el:
            raise ProbeError(f"Unable to create AXUIElement for pid {pid}.", kind="runtime")

        node_budget = [max_nodes]
        ax_el_type = ax.AXUIElementGetTypeID()
        cf_array_type = cf.CFArrayGetTypeID()

        def read_scalar(el: int, attr: str) -> Any:
            ref = self._ax_copy_attr(el, attr)
            if not ref:
                return None
            try:
                return self._cf_to_py(ref)
            finally:
                cf.CFRelease(ref)

        def walk(el: int, depth: int) -> dict[str, Any] | None:
            if depth > max_depth or node_budget[0] <= 0:
                return None

            pos = read_scalar(el, "AXPosition")
            size = read_scalar(el, "AXSize")
            el_rect: Rect | None = None
            if isinstance(pos, dict) and isinstance(size, dict):
                w = float(size.get("width", 0.0))
                h = float(size.get("height", 0.0))
                if w > 0 and h > 0:
                    el_rect = Rect(float(pos.get("x", 0.0)), float(pos.get("y", 0.0)), w, h)

            role = read_scalar(el, "AXRole")
            # Skip deep Chromium web content subtrees unless explicitly inspecting them.
            if role == "AXWebArea" and depth > 1:
                if region_rect and el_rect and not el_rect.intersects(region_rect):
                    return None
                node_budget[0] -= 1
                return {
                    "role": role,
                    "title": read_scalar(el, "AXTitle") or "",
                    "frame": el_rect.to_dict() if el_rect else None,
                    "truncated": "web_area",
                }

            children_nodes: list[dict[str, Any]] = []
            if depth < max_depth and node_budget[0] > 0:
                children_ref = self._ax_copy_attr(el, "AXChildren")
                if children_ref:
                    try:
                        if cf.CFGetTypeID(children_ref) == cf_array_type:
                            count = cf.CFArrayGetCount(children_ref)
                            for i in range(count):
                                if node_budget[0] <= 0:
                                    break
                                child_ptr = cf.CFArrayGetValueAtIndex(children_ref, i)
                                if child_ptr and cf.CFGetTypeID(child_ptr) == ax_el_type:
                                    child_node = walk(int(child_ptr), depth + 1)
                                    if child_node is not None:
                                        children_nodes.append(child_node)
                    finally:
                        cf.CFRelease(children_ref)

            in_region = (
                region_rect is None
                or el_rect is None
                or el_rect.intersects(region_rect)
            )
            if not in_region and not children_nodes:
                return None

            node_budget[0] -= 1
            node: dict[str, Any] = {
                "role": role or "",
                "subrole": read_scalar(el, "AXSubrole") or "",
                "identifier": read_scalar(el, "AXIdentifier") or "",
                "title": read_scalar(el, "AXTitle") or "",
                "description": read_scalar(el, "AXDescription") or "",
                "help": read_scalar(el, "AXHelp") or "",
                "enabled": read_scalar(el, "AXEnabled"),
                "focused": read_scalar(el, "AXFocused"),
            }
            val = read_scalar(el, "AXValue")
            if isinstance(val, (str, int, float, bool)):
                node["value"] = val[:160] if isinstance(val, str) else val
            if el_rect is not None:
                node["frame"] = el_rect.to_dict()
                node["relative_frame"] = Rect(
                    el_rect.x - window_frame.x,
                    el_rect.y - window_frame.y,
                    el_rect.width,
                    el_rect.height,
                ).to_dict()
            if children_nodes:
                node["children"] = children_nodes
            return node

        try:
            windows_ref = self._ax_copy_attr(app_el, "AXWindows")
            roots: list[dict[str, Any]] = []
            if windows_ref:
                try:
                    if cf.CFGetTypeID(windows_ref) == cf_array_type:
                        count = cf.CFArrayGetCount(windows_ref)
                        for i in range(count):
                            win_ptr = cf.CFArrayGetValueAtIndex(windows_ref, i)
                            if win_ptr and cf.CFGetTypeID(win_ptr) == ax_el_type:
                                parsed = walk(int(win_ptr), 0)
                                if parsed is not None:
                                    roots.append(parsed)
                finally:
                    cf.CFRelease(windows_ref)
            return roots
        finally:
            cf.CFRelease(app_el)

    def capture_window_png(
        self, window_id: int, out_path: Path, *, include_cursor: bool = False
    ) -> None:
        self.require_screen_recording()
        screencapture = shutil.which("screencapture")
        if not screencapture:
            raise ProbeError("screencapture tool not found.", kind="missing_tool")
        out_path.parent.mkdir(parents=True, exist_ok=True)
        cmd = [screencapture, "-l", str(int(window_id)), "-o", "-x"]
        if include_cursor:
            cmd.append("-C")
        cmd.append(str(out_path))
        res = subprocess.run(cmd, capture_output=True, text=True, check=False)
        if res.returncode != 0 or not out_path.is_file():
            detail = res.stderr.strip() or res.stdout.strip() or "unknown screencapture failure"
            raise ProbeError(f"Window capture failed: {detail}", kind="capture_failed")

    def start_screen_rect_video(
        self, screen_rect: Rect, duration_ms: int, out_path: Path
    ) -> subprocess.Popen[str]:
        self.require_screen_recording()
        screencapture = shutil.which("screencapture")
        if not screencapture:
            raise ProbeError("screencapture tool not found.", kind="missing_tool")
        out_path.parent.mkdir(parents=True, exist_ok=True)
        seconds = max(1, int(math.ceil(duration_ms / 1000.0)))
        rect_arg = (
            f"{int(round(screen_rect.x))},{int(round(screen_rect.y))},"
            f"{int(round(screen_rect.width))},{int(round(screen_rect.height))}"
        )
        cmd = [screencapture, "-v", "-V", str(seconds), "-R", rect_arg, "-x", str(out_path)]
        return subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)

    def post_mouse_move(self, x: float, y: float) -> None:
        cf, cg, _ = self._load_frameworks()
        evt = cg.CGEventCreateMouseEvent(None, 5, _CGPoint(x, y), 0)  # kCGEventMouseMoved = 5
        try:
            cg.CGEventPost(0, evt)  # kCGHIDEventTap = 0
        finally:
            cf.CFRelease(evt)

    def post_mouse_click(
        self, x: float, y: float, *, button: str = "left", click_count: int = 1
    ) -> None:
        cf, cg, _ = self._load_frameworks()
        if button == "right":
            down_type, up_type, btn_code = 3, 4, 1
        else:
            down_type, up_type, btn_code = 1, 2, 0

        self.post_mouse_move(x, y)
        time.sleep(0.015)
        for state in range(1, click_count + 1):
            down = cg.CGEventCreateMouseEvent(None, down_type, _CGPoint(x, y), btn_code)
            up = cg.CGEventCreateMouseEvent(None, up_type, _CGPoint(x, y), btn_code)
            try:
                cg.CGEventSetIntegerValueField(down, 1, state)  # kCGMouseEventClickState = 1
                cg.CGEventSetIntegerValueField(up, 1, state)
                cg.CGEventPost(0, down)
                time.sleep(0.02)
                cg.CGEventPost(0, up)
            finally:
                cf.CFRelease(down)
                cf.CFRelease(up)
            if state < click_count:
                time.sleep(0.04)

    def post_scroll(
        self, x: float, y: float, dx: int, dy: int, *, units: str = "pixel"
    ) -> None:
        cf, cg, _ = self._load_frameworks()
        self.post_mouse_move(x, y)
        time.sleep(0.015)
        unit_code = 0 if units == "pixel" else 1  # 0=kCGScrollEventUnitPixel, 1=Line
        evt = cg.CGEventCreateScrollWheelEvent2(None, unit_code, 2, int(dy), int(dx), 0)
        try:
            cg.CGEventPost(0, evt)
        finally:
            cf.CFRelease(evt)

    def post_key(self, key: str, modifiers: Sequence[str] = ()) -> None:
        cf, cg, _ = self._load_frameworks()
        keycode = KEYCODE_MAP.get(key.lower())
        if keycode is None:
            raise ProbeError(f"Unsupported key '{key}'.", kind="invalid_input")
        flags = 0
        for mod in modifiers:
            flag = MODIFIER_FLAGS.get(mod.lower())
            if flag is None:
                raise ProbeError(f"Unsupported modifier '{mod}'.", kind="invalid_input")
            flags |= flag
        down = cg.CGEventCreateKeyboardEvent(None, keycode, True)
        up = cg.CGEventCreateKeyboardEvent(None, keycode, False)
        try:
            if flags:
                cg.CGEventSetFlags(down, flags)
                cg.CGEventSetFlags(up, flags)
            cg.CGEventPost(0, down)
            time.sleep(0.02)
            cg.CGEventPost(0, up)
        finally:
            cf.CFRelease(down)
            cf.CFRelease(up)


# ---------------------------------------------------------------------------
# Subcommand logic
# ---------------------------------------------------------------------------


def select_target_window(
    discovery: dict[str, Any],
    app_name: str,
    *,
    window_id: int | None = None,
    window_index: int = 0,
) -> WindowInfo:
    """Select the target WindowInfo from discovery results or raise a clean error."""
    raw_windows = discovery.get("windows", [])
    if not raw_windows:
        raise ProbeError(
            f"Target application '{app_name}' is not running or has no visible windows.",
            kind="app_not_running",
            exit_code=3,
        )

    chosen: dict[str, Any] | None = None
    if window_id is not None:
        for item in raw_windows:
            if int(item["window_id"]) == int(window_id):
                chosen = item
                break
        if chosen is None:
            raise ProbeError(
                f"Window ID {window_id} was not found for running application '{app_name}'.",
                kind="app_not_running",
                exit_code=3,
            )
    else:
        if window_index < 0 or window_index >= len(raw_windows):
            raise ProbeError(
                f"Window index {window_index} out of range (found {len(raw_windows)} windows for '{app_name}').",
                kind="invalid_input",
            )
        chosen = raw_windows[window_index]

    f = chosen["frame"]
    return WindowInfo(
        window_id=int(chosen["window_id"]),
        owner_name=str(chosen["owner_name"]),
        pid=int(chosen["pid"]),
        bundle_id=str(chosen.get("bundle_id", "")),
        title=str(chosen.get("title", "")),
        layer=int(chosen.get("layer", 0)),
        frame=Rect(float(f["x"]), float(f["y"]), float(f["width"]), float(f["height"])),
        backing_scale=float(chosen.get("backing_scale", 2.0)),
        is_onscreen=bool(chosen.get("is_onscreen", True)),
        appearance=str(chosen.get("appearance", discovery.get("global_appearance", "light"))),
    )


def run_inspect_app(
    bridge: MacOSBridge,
    *,
    app_name: str,
    region: str = "full",
    window_id: int | None = None,
    window_index: int = 0,
    max_depth: int = 6,
    max_nodes: int = 250,
    include_overlays: bool = False,
    window_only: bool = False,
) -> dict[str, Any]:
    discovery = bridge.discover_app_windows(
        app_name,
        include_overlays=include_overlays or region.lower() in ("popover", "modal"),
    )
    target = select_target_window(
        discovery, app_name, window_id=window_id, window_index=window_index
    )
    region_rect = resolve_named_region(region, target.frame)
    result: dict[str, Any] = {
        "app": app_name,
        "global_appearance": discovery.get("global_appearance", "light"),
        "target_window": target.to_dict(),
        "windows": discovery.get("windows", []),
        "region": {
            "spec": region,
            "screen_rect": region_rect.to_dict(),
        },
    }
    if not window_only:
        result["accessibility_tree"] = bridge.dump_ax_tree(
            target.pid,
            target.frame,
            region_rect=region_rect,
            max_depth=max_depth,
            max_nodes=max_nodes,
        )
    return result


def run_capture_window(
    bridge: MacOSBridge,
    *,
    app_name: str,
    out_path: Path,
    crop_spec: str | None = None,
    coords: str = "points",
    window_id: int | None = None,
    window_index: int = 0,
    include_cursor: bool = False,
) -> dict[str, Any]:
    bridge.require_screen_recording()
    discovery = bridge.discover_app_windows(app_name, include_overlays=window_id is not None)
    target = select_target_window(
        discovery, app_name, window_id=window_id, window_index=window_index
    )

    crop_rect = parse_rect(crop_spec) if crop_spec else None
    applied_crop: dict[str, int] | None = None

    if crop_rect is None:
        bridge.capture_window_png(target.window_id, out_path, include_cursor=include_cursor)
        pixel_w, pixel_h = read_png_dimensions(out_path)
    else:
        with tempfile.TemporaryDirectory(prefix="arc_parity_cap_") as tmpdir:
            raw_png = Path(tmpdir) / "window.png"
            bridge.capture_window_png(target.window_id, raw_png, include_cursor=include_cursor)
            full_img = decode_png_rgba(raw_png)
            px, py, pw, ph = relative_rect_to_pixel_crop(
                crop_rect,
                target.frame,
                target.backing_scale,
                full_img.width,
                full_img.height,
                coords=coords,
            )
            cropped = crop_rgba_image(full_img, px, py, pw, ph)
            encode_png_rgba(cropped, out_path)
            pixel_w, pixel_h = cropped.width, cropped.height
            applied_crop = {"x": px, "y": py, "width": pw, "height": ph}

    return {
        "app": app_name,
        "out": str(out_path),
        "window_id": target.window_id,
        "window_frame": target.frame.to_dict(),
        "backing_scale": target.backing_scale,
        "appearance": target.appearance,
        "crop_pixels": applied_crop,
        "pixel_size": {"width": pixel_w, "height": pixel_h},
    }


def parse_interaction_steps(steps_arg: str) -> list[dict[str, Any]]:
    """Load and validate an interaction step list from a JSON file path or inline JSON string."""
    candidate = Path(steps_arg)
    if candidate.is_file():
        raw_text = candidate.read_text(encoding="utf-8")
    else:
        raw_text = steps_arg
    try:
        parsed = json.loads(raw_text)
    except json.JSONDecodeError as exc:
        raise ProbeError(f"Invalid steps JSON: {exc}", kind="invalid_input") from exc

    if isinstance(parsed, dict) and isinstance(parsed.get("steps"), list):
        steps = parsed["steps"]
    elif isinstance(parsed, list):
        steps = parsed
    else:
        raise ProbeError(
            "Steps JSON must be a list of step objects or an object with a 'steps' list.",
            kind="invalid_input",
        )

    validated: list[dict[str, Any]] = []
    for idx, step in enumerate(steps):
        if not isinstance(step, dict):
            raise ProbeError(f"Step {idx} must be a JSON object.", kind="invalid_input")
        action = str(step.get("action", "")).strip().lower()
        if action not in VALID_STEP_ACTIONS:
            raise ProbeError(
                f"Step {idx} has unsupported action '{action}'. "
                f"Expected one of: {', '.join(sorted(VALID_STEP_ACTIONS))}.",
                kind="invalid_input",
            )
        if action in ("move", "hover", "click", "double_click", "right_click", "scroll"):
            if "x" not in step or "y" not in step:
                raise ProbeError(
                    f"Step {idx} ('{action}') requires numeric 'x' and 'y' coordinates.",
                    kind="invalid_input",
                )
        if action == "key" and not step.get("key"):
            raise ProbeError(f"Step {idx} ('key') requires a 'key' field.", kind="invalid_input")
        if action == "wait" and "ms" not in step:
            raise ProbeError(f"Step {idx} ('wait') requires an 'ms' field.", kind="invalid_input")
        if action in ("capture", "record_video") and not step.get("name"):
            raise ProbeError(
                f"Step {idx} ('{action}') requires a 'name' field.", kind="invalid_input"
            )
        validated.append({**step, "action": action})
    return validated


def run_interact_and_capture(
    bridge: MacOSBridge,
    *,
    app_name: str,
    steps: Sequence[dict[str, Any]],
    out_dir: Path,
    window_id: int | None = None,
    window_index: int = 0,
) -> dict[str, Any]:
    needs_input = any(
        step["action"] in INPUT_ACTIONS
        or (step["action"] == "record_video" and isinstance(step.get("trigger"), dict))
        for step in steps
    )
    needs_capture = any(step["action"] in CAPTURE_ACTIONS for step in steps)
    if needs_input:
        bridge.require_accessibility()
    if needs_capture:
        bridge.require_screen_recording()

    discovery = bridge.discover_app_windows(app_name, include_overlays=window_id is not None)
    target = select_target_window(
        discovery, app_name, window_id=window_id, window_index=window_index
    )
    out_dir.mkdir(parents=True, exist_ok=True)

    def resolve_xy(step: dict[str, Any]) -> tuple[float, float]:
        if step.get("coords") == "screen":
            return (float(step["x"]), float(step["y"]))
        return relative_point_to_screen(target.frame, float(step["x"]), float(step["y"]))

    def execute_step(step: dict[str, Any]) -> dict[str, Any]:
        action = step["action"]
        started = time.monotonic()
        record: dict[str, Any] = {"action": action}

        if action == "activate":
            bridge.activate_app(target.pid)
        elif action in ("move", "hover"):
            sx, sy = resolve_xy(step)
            bridge.post_mouse_move(sx, sy)
            record["screen_point"] = {"x": sx, "y": sy}
        elif action == "click":
            sx, sy = resolve_xy(step)
            bridge.post_mouse_click(sx, sy, button="left", click_count=1)
            record["screen_point"] = {"x": sx, "y": sy}
        elif action == "double_click":
            sx, sy = resolve_xy(step)
            bridge.post_mouse_click(sx, sy, button="left", click_count=2)
            record["screen_point"] = {"x": sx, "y": sy}
        elif action == "right_click":
            sx, sy = resolve_xy(step)
            bridge.post_mouse_click(sx, sy, button="right", click_count=1)
            record["screen_point"] = {"x": sx, "y": sy}
        elif action == "scroll":
            sx, sy = resolve_xy(step)
            bridge.post_scroll(
                sx,
                sy,
                int(step.get("dx", 0)),
                int(step.get("dy", -40)),
                units=str(step.get("units", "pixel")),
            )
            record["screen_point"] = {"x": sx, "y": sy}
        elif action == "key":
            bridge.post_key(str(step["key"]), list(step.get("modifiers", [])))
            record["key"] = step["key"]
            record["modifiers"] = list(step.get("modifiers", []))
        elif action == "wait":
            time.sleep(max(0.0, float(step["ms"]) / 1000.0))
        elif action == "capture":
            name = Path(str(step["name"])).name
            if not name.endswith(".png"):
                name += ".png"
            dest = out_dir / name
            crop_spec = step.get("crop")
            cap_meta = run_capture_window(
                bridge,
                app_name=app_name,
                out_path=dest,
                crop_spec=str(crop_spec) if crop_spec else None,
                coords=str(step.get("coords", "points")),
                window_id=target.window_id,
                include_cursor=bool(step.get("include_cursor", False)),
            )
            record["output"] = str(dest)
            record["pixel_size"] = cap_meta["pixel_size"]
        elif action == "record_video":
            name = Path(str(step["name"])).name
            if not name.endswith(".mov"):
                name += ".mov"
            dest = out_dir / name
            duration_ms = int(step.get("duration_ms", 1500))
            crop_spec = step.get("crop")
            rec_rect = (
                relative_rect_to_screen(target.frame, parse_rect(str(crop_spec)))
                if crop_spec
                else target.frame
            )
            proc = bridge.start_screen_rect_video(rec_rect, duration_ms, dest)
            trigger = step.get("trigger")
            if isinstance(trigger, dict):
                pre_roll_ms = int(step.get("pre_roll_ms", 150))
                time.sleep(max(0.0, pre_roll_ms / 1000.0))
                trigger_step = parse_interaction_steps(json.dumps([trigger]))[0]
                record["trigger_result"] = execute_step(trigger_step)
            _stdout, stderr = proc.communicate(timeout=max(10.0, duration_ms / 1000.0 + 10.0))
            if proc.returncode != 0 or not dest.is_file():
                raise ProbeError(
                    f"Video capture failed: {stderr.strip() or 'unknown screencapture error'}",
                    kind="capture_failed",
                )
            record["output"] = str(dest)
            record["screen_rect"] = rec_rect.to_dict()

        wait_ms = float(step.get("wait_ms", 0))
        if wait_ms > 0 and action != "wait":
            time.sleep(wait_ms / 1000.0)
        record["elapsed_ms"] = round((time.monotonic() - started) * 1000.0, 1)
        return record

    executed = [execute_step(step) for step in steps]
    manifest = {
        "app": app_name,
        "window": target.to_dict(),
        "out_dir": str(out_dir),
        "steps": executed,
    }
    (out_dir / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    return manifest


def _probe_video_metadata(video_path: Path) -> tuple[float, int, int]:
    """Read (fps, width, height) from a video using ffprobe."""
    ffprobe = shutil.which("ffprobe")
    if not ffprobe:
        raise ProbeError(
            "ffprobe (from ffmpeg) is required for analyze-motion.", kind="missing_tool"
        )
    res = subprocess.run(
        [
            ffprobe,
            "-v",
            "error",
            "-select_streams",
            "v:0",
            "-show_entries",
            "stream=width,height,r_frame_rate,avg_frame_rate",
            "-of",
            "json",
            str(video_path),
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0:
        raise ProbeError(f"ffprobe failed on {video_path}: {res.stderr.strip()}", kind="runtime")
    data = json.loads(res.stdout)
    streams = data.get("streams") or []
    if not streams:
        raise ProbeError(f"No video stream found in {video_path}.", kind="invalid_input")
    stream = streams[0]
    rate_str = stream.get("avg_frame_rate") or stream.get("r_frame_rate") or "60/1"
    if "/" in rate_str:
        num, den = rate_str.split("/", 1)
        fps = float(num) / max(1.0, float(den))
    else:
        fps = float(rate_str)
    if fps <= 0:
        fps = 60.0
    return (fps, int(stream["width"]), int(stream["height"]))


def run_analyze_motion(
    *,
    video_path: Path,
    roi_spec: str | None,
    out_dir: Path,
    fps_override: float | None = None,
    pixel_threshold: float = 12.0,
) -> tuple[MotionAnalysisResult, str]:
    if not video_path.is_file():
        raise ProbeError(f"Video file not found: {video_path}", kind="invalid_input")
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        raise ProbeError("ffmpeg is required for analyze-motion.", kind="missing_tool")

    native_fps, vid_w, vid_h = _probe_video_metadata(video_path)
    effective_fps = fps_override if (fps_override and fps_override > 0) else native_fps

    filters: list[str] = []
    if fps_override and fps_override > 0:
        filters.append(f"fps={fps_override:g}")
    if roi_spec:
        roi = parse_rect(roi_spec)
        rx = max(0, min(int(round(roi.x)), vid_w - 1))
        ry = max(0, min(int(round(roi.y)), vid_h - 1))
        rw = max(1, min(int(round(roi.width)), vid_w - rx))
        rh = max(1, min(int(round(roi.height)), vid_h - ry))
        filters.append(f"crop={rw}:{rh}:{rx}:{ry}")
        frame_w, frame_h = rw, rh
    else:
        frame_w, frame_h = vid_w, vid_h

    out_dir.mkdir(parents=True, exist_ok=True)
    frames_dir = out_dir / "frames"
    frames_dir.mkdir(parents=True, exist_ok=True)

    extract_cmd = [ffmpeg, "-v", "error", "-y", "-i", str(video_path)]
    if filters:
        extract_cmd.extend(["-vf", ",".join(filters)])
    extract_cmd.append(str(frames_dir / "frame_%04d.png"))
    res = subprocess.run(extract_cmd, capture_output=True, text=True, check=False)
    if res.returncode != 0:
        raise ProbeError(f"ffmpeg frame extraction failed: {res.stderr.strip()}", kind="runtime")

    raw_cmd = [ffmpeg, "-v", "error", "-i", str(video_path)]
    if filters:
        raw_cmd.extend(["-vf", ",".join(filters)])
    raw_cmd.extend(["-f", "rawvideo", "-pix_fmt", "rgba", "-"])
    raw_res = subprocess.run(raw_cmd, capture_output=True, check=False)
    if raw_res.returncode != 0:
        raise ProbeError("ffmpeg raw RGBA decode failed.", kind="runtime")

    frame_bytes = frame_w * frame_h * 4
    total = len(raw_res.stdout) // frame_bytes
    if total == 0:
        raise ProbeError("No frames were extracted from the video.", kind="runtime")

    rgba_frames = [
        RGBAImage(frame_w, frame_h, raw_res.stdout[i * frame_bytes : (i + 1) * frame_bytes])
        for i in range(total)
    ]
    metrics = extract_frame_metrics_from_rgba(
        rgba_frames, fps=effective_fps, pixel_threshold=pixel_threshold
    )
    summary = summarize_motion_curve(metrics, fps=effective_fps)
    markdown = format_motion_markdown(summary)

    (out_dir / "motion_curve.json").write_text(
        json.dumps(summary.to_dict(), indent=2) + "\n", encoding="utf-8"
    )
    (out_dir / "motion_curve.md").write_text(markdown, encoding="utf-8")
    return (summary, markdown)


def _find_bundle_executable(app_path: Path) -> Path | None:
    info_plist = app_path / "Contents" / "Info.plist"
    if info_plist.is_file():
        with info_plist.open("rb") as handle:
            plist = plistlib.load(handle)
        exe_name = plist.get("CFBundleExecutable")
        if exe_name:
            candidate = app_path / "Contents" / "MacOS" / str(exe_name)
            if candidate.is_file():
                return candidate
    macos_dir = app_path / "Contents" / "MacOS"
    if macos_dir.is_dir():
        for entry in sorted(macos_dir.iterdir()):
            if entry.is_file():
                return entry
    return None


def probe_app_bundle(
    app_path: Path,
    query: str,
    *,
    limit: int = 50,
    include_resources: bool = True,
    include_assets: bool = True,
    include_symbols: bool = True,
    bundle_filter: str | None = None,
    run_cmd: Callable[..., subprocess.CompletedProcess[str]] = subprocess.run,
) -> dict[str, Any]:
    """Read-only inspection of bundle resources, Assets.car catalogs, and Swift/ObjC symbols."""
    if not app_path.exists():
        raise ProbeError(f"Application bundle not found: {app_path}", kind="invalid_input")
    term = query.strip()
    if not term:
        raise ProbeError("Query term must be non-empty.", kind="invalid_input")
    term_lower = term.lower()
    bundle_filter_lower = bundle_filter.lower() if bundle_filter else None

    resources_dir = app_path / "Contents" / "Resources"
    resource_matches: list[str] = []
    asset_matches: list[dict[str, Any]] = []
    symbol_matches: list[dict[str, str]] = []
    binary_strings: list[str] = []
    car_files: list[Path] = []

    if resources_dir.is_dir():
        for root, _dirs, files in os.walk(resources_dir):
            root_path = Path(root)
            rel_root = root_path.relative_to(resources_dir)
            if bundle_filter_lower and bundle_filter_lower not in str(rel_root).lower():
                continue
            for filename in files:
                full = root_path / filename
                rel = str(full.relative_to(app_path))
                if filename == "Assets.car":
                    car_files.append(full)
                if include_resources and len(resource_matches) < limit:
                    if term_lower in rel.lower():
                        resource_matches.append(rel)

    if include_assets and car_files:
        assetutil = shutil.which("assetutil") or "/usr/bin/assetutil"
        if Path(assetutil).exists():
            # Prioritize catalogs whose parent bundle name matches query.
            car_files.sort(key=lambda p: (0 if term_lower in str(p).lower() else 1, str(p)))

            def inspect_car(car_path: Path) -> list[dict[str, Any]]:
                res = run_cmd(
                    [assetutil, "--info", str(car_path)],
                    capture_output=True,
                    text=True,
                    check=False,
                )
                if res.returncode != 0 or not res.stdout.strip():
                    return []
                try:
                    entries = json.loads(res.stdout)
                except json.JSONDecodeError:
                    return []
                hits: list[dict[str, Any]] = []
                rel_car = str(car_path.relative_to(app_path))
                for entry in entries:
                    if not isinstance(entry, dict):
                        continue
                    name = str(entry.get("Name", ""))
                    rendition = str(entry.get("RenditionName", ""))
                    if term_lower in name.lower() or term_lower in rendition.lower():
                        hits.append(
                            {
                                "catalog": rel_car,
                                "name": name,
                                "rendition_name": rendition,
                                "asset_type": entry.get("AssetType", ""),
                                "scale": entry.get("Scale"),
                                "pixel_width": entry.get("PixelWidth"),
                                "pixel_height": entry.get("PixelHeight"),
                                "appearance": entry.get("Appearance", ""),
                            }
                        )
                return hits

            with ThreadPoolExecutor(max_workers=min(8, len(car_files))) as pool:
                for hits in pool.map(inspect_car, car_files):
                    for hit in hits:
                        asset_matches.append(hit)
                        if len(asset_matches) >= limit:
                            break
                    if len(asset_matches) >= limit:
                        break

    if include_symbols:
        exe = _find_bundle_executable(app_path)
        nm_bin = shutil.which("nm")
        if exe and nm_bin:
            res = run_cmd(
                [nm_bin, "-j", str(exe)],
                capture_output=True,
                text=True,
                check=False,
            )
            matched_raw: list[str] = []
            seen_syms: set[str] = set()
            if res.returncode == 0:
                for line in res.stdout.splitlines():
                    sym = line.strip()
                    if sym and sym not in seen_syms and term_lower in sym.lower():
                        seen_syms.add(sym)
                        matched_raw.append(sym)
                        if len(matched_raw) >= limit:
                            break

            demangled: list[str] = list(matched_raw)
            demangle_bin = shutil.which("swift-demangle")
            if matched_raw and demangle_bin:
                dem = run_cmd(
                    [demangle_bin, "--compact"],
                    input="\n".join(matched_raw) + "\n",
                    capture_output=True,
                    text=True,
                    check=False,
                )
                if dem.returncode == 0:
                    lines = dem.stdout.splitlines()
                    if len(lines) == len(matched_raw):
                        demangled = lines

            for raw_sym, clean_sym in zip(matched_raw, demangled):
                symbol_matches.append({"symbol": raw_sym, "demangled": clean_sym})

        strings_bin = shutil.which("strings")
        if exe and strings_bin:
            s_res = run_cmd(
                [strings_bin, "-n", "6", str(exe)],
                capture_output=True,
                text=True,
                check=False,
            )
            if s_res.returncode == 0:
                seen_str: set[str] = set()
                for line in s_res.stdout.splitlines():
                    text = line.strip()
                    if text and text not in seen_str and term_lower in text.lower():
                        seen_str.add(text)
                        binary_strings.append(text)
                        if len(binary_strings) >= limit:
                            break

    return {
        "app": str(app_path),
        "query": term,
        "catalogs_scanned": len(car_files) if include_assets else 0,
        "resources": resource_matches,
        "assets": asset_matches,
        "symbols": symbol_matches,
        "binary_strings": binary_strings,
    }


# ---------------------------------------------------------------------------
# CLI entrypoint
# ---------------------------------------------------------------------------


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="arc_parity_probe.py",
        description="Live Arc interactive exploration and side-by-side parity verification tool.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_inspect = sub.add_parser(
        "inspect-app",
        help="Discover running app windows and dump Accessibility hierarchy around a region.",
    )
    p_inspect.add_argument("--app", required=True, help="Target application name (e.g. Arc, RiArc).")
    p_inspect.add_argument(
        "--region",
        default="full",
        help="Named region (sidebar, toolbar, popover, modal, full) or relative x,y,w,h.",
    )
    p_inspect.add_argument("--window-id", type=int, default=None, help="Explicit CGWindowID.")
    p_inspect.add_argument("--window-index", type=int, default=0, help="Window index (default: 0).")
    p_inspect.add_argument("--max-depth", type=int, default=6, help="Max AX tree depth.")
    p_inspect.add_argument("--max-nodes", type=int, default=250, help="Max AX nodes returned.")
    p_inspect.add_argument(
        "--include-overlays",
        action="store_true",
        help="Include non-zero layer windows (popovers, menus, panels).",
    )
    p_inspect.add_argument(
        "--window-only",
        action="store_true",
        help="Only inspect window list/metadata without querying Accessibility.",
    )
    p_inspect.add_argument("--out", type=Path, default=None, help="Optional JSON output file.")

    p_cap = sub.add_parser(
        "capture-window",
        help="Capture pixel-exact 2x Retina window screenshot via screencapture.",
    )
    p_cap.add_argument("--app", required=True, help="Target application name (e.g. Arc, RiArc).")
    p_cap.add_argument("--out", required=True, type=Path, help="Output PNG path.")
    p_cap.add_argument("--crop", default=None, help="Optional crop rectangle x,y,w,h.")
    p_cap.add_argument(
        "--coords",
        choices=("points", "pixels"),
        default="points",
        help="Coordinate units for --crop (default: points).",
    )
    p_cap.add_argument("--window-id", type=int, default=None, help="Explicit CGWindowID.")
    p_cap.add_argument("--window-index", type=int, default=0, help="Window index (default: 0).")
    p_cap.add_argument(
        "--include-cursor",
        action="store_true",
        help="Include the mouse cursor in the captured PNG.",
    )

    p_act = sub.add_parser(
        "interact-and-capture",
        help="Execute deterministic hover/click/scroll/key steps and capture PNGs or video.",
    )
    p_act.add_argument("--app", required=True, help="Target application name (e.g. Arc, RiArc).")
    p_act.add_argument(
        "--steps",
        required=True,
        help="JSON file path or inline JSON array of interaction steps.",
    )
    p_act.add_argument("--out-dir", required=True, type=Path, help="Directory for captured artifacts.")
    p_act.add_argument("--window-id", type=int, default=None, help="Explicit CGWindowID.")
    p_act.add_argument("--window-index", type=int, default=0, help="Window index (default: 0).")

    p_motion = sub.add_parser(
        "analyze-motion",
        help="Extract video frames via ffmpeg and compute ROI motion curves.",
    )
    p_motion.add_argument("--video", required=True, type=Path, help="Input .mov or .mp4 clip.")
    p_motion.add_argument(
        "--roi",
        default=None,
        help="Optional pixel ROI rectangle x,y,w,h within the video.",
    )
    p_motion.add_argument("--out-dir", required=True, type=Path, help="Output directory for frames and curves.")
    p_motion.add_argument("--fps", type=float, default=None, help="Optional target extraction FPS.")
    p_motion.add_argument(
        "--threshold",
        type=float,
        default=12.0,
        help="Per-channel RGB delta threshold for active pixels (default: 12).",
    )
    p_motion.add_argument(
        "--format",
        choices=("markdown", "json", "both"),
        default="markdown",
        help="Stdout output format (default: markdown).",
    )

    p_cmp = sub.add_parser(
        "compare",
        help="Generate a labeled side-by-side 2x Retina contact sheet and diff summary.",
    )
    p_cmp.add_argument("--arc", required=True, type=Path, help="Reference Arc PNG path.")
    p_cmp.add_argument("--riarc", required=True, type=Path, help="RiArc PNG path.")
    p_cmp.add_argument("--out", required=True, type=Path, help="Output contact sheet PNG path.")
    p_cmp.add_argument("--label-arc", default="Arc", help="Left header label.")
    p_cmp.add_argument("--label-riarc", default="RiArc", help="Right header label.")
    p_cmp.add_argument("--diff-out", type=Path, default=None, help="Optional diff heatmap PNG path.")
    p_cmp.add_argument(
        "--threshold",
        type=int,
        default=8,
        help="Per-channel RGB threshold for differing pixels (default: 8).",
    )
    p_cmp.add_argument(
        "--renderer",
        choices=("auto", "pil", "appkit", "python"),
        default="auto",
        help="Contact sheet renderer (default: auto).",
    )

    p_bin = sub.add_parser(
        "probe-binary",
        help="Read-only lookup of Assets.car entries, bundle resources, and Swift symbols.",
    )
    p_bin.add_argument(
        "--app",
        required=True,
        type=Path,
        help="Path to .app bundle (e.g. /Applications/Arc.app).",
    )
    p_bin.add_argument("--query", required=True, help="Case-insensitive search term.")
    p_bin.add_argument("--limit", type=int, default=50, help="Max matches per category.")
    p_bin.add_argument("--bundle", default=None, help="Optional resource bundle name filter.")
    mode = p_bin.add_mutually_exclusive_group()
    mode.add_argument("--assets-only", action="store_true", help="Only query Assets.car catalogs.")
    mode.add_argument("--symbols-only", action="store_true", help="Only query binary symbols.")
    mode.add_argument("--resources-only", action="store_true", help="Only query resource filenames.")
    p_bin.add_argument("--out", type=Path, default=None, help="Optional JSON output file.")

    return parser


def main(
    argv: Sequence[str] | None = None,
    *,
    bridge: MacOSBridge | None = None,
) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    active_bridge = bridge or MacOSBridge()

    try:
        if args.command == "inspect-app":
            payload = run_inspect_app(
                active_bridge,
                app_name=args.app,
                region=args.region,
                window_id=args.window_id,
                window_index=args.window_index,
                max_depth=args.max_depth,
                max_nodes=args.max_nodes,
                include_overlays=args.include_overlays,
                window_only=args.window_only,
            )
            encoded = json.dumps(payload, indent=2)
            if args.out:
                args.out.parent.mkdir(parents=True, exist_ok=True)
                args.out.write_text(encoded + "\n", encoding="utf-8")
            print(encoded)
            return 0

        if args.command == "capture-window":
            payload = run_capture_window(
                active_bridge,
                app_name=args.app,
                out_path=args.out,
                crop_spec=args.crop,
                coords=args.coords,
                window_id=args.window_id,
                window_index=args.window_index,
                include_cursor=args.include_cursor,
            )
            print(json.dumps(payload, indent=2))
            return 0

        if args.command == "interact-and-capture":
            steps = parse_interaction_steps(args.steps)
            payload = run_interact_and_capture(
                active_bridge,
                app_name=args.app,
                steps=steps,
                out_dir=args.out_dir,
                window_id=args.window_id,
                window_index=args.window_index,
            )
            print(json.dumps(payload, indent=2))
            return 0

        if args.command == "analyze-motion":
            result, markdown = run_analyze_motion(
                video_path=args.video,
                roi_spec=args.roi,
                out_dir=args.out_dir,
                fps_override=args.fps,
                pixel_threshold=args.threshold,
            )
            if args.format == "json":
                print(json.dumps(result.to_dict(), indent=2))
            elif args.format == "both":
                print(markdown)
                print(json.dumps(result.to_dict(), indent=2))
            else:
                print(markdown, end="")
            return 0

        if args.command == "compare":
            summary = compose_contact_sheet(
                args.arc,
                args.riarc,
                args.out,
                label_arc=args.label_arc,
                label_riarc=args.label_riarc,
                pixel_threshold=args.threshold,
                diff_out=args.diff_out,
                renderer=args.renderer,
            )
            print(json.dumps(summary.to_dict(), indent=2))
            return 0

        if args.command == "probe-binary":
            include_resources = not (args.assets_only or args.symbols_only)
            include_assets = not (args.symbols_only or args.resources_only)
            include_symbols = not (args.assets_only or args.resources_only)
            payload = probe_app_bundle(
                args.app,
                args.query,
                limit=args.limit,
                include_resources=include_resources,
                include_assets=include_assets,
                include_symbols=include_symbols,
                bundle_filter=args.bundle,
            )
            encoded = json.dumps(payload, indent=2)
            if args.out:
                args.out.parent.mkdir(parents=True, exist_ok=True)
                args.out.write_text(encoded + "\n", encoding="utf-8")
            print(encoded)
            return 0

        raise ProbeError(f"Unknown command: {args.command}", kind="invalid_input")

    except ProbeError as exc:
        print(f"Error [{exc.kind}]: {exc}", file=sys.stderr)
        return exc.exit_code


if __name__ == "__main__":
    raise SystemExit(main())
