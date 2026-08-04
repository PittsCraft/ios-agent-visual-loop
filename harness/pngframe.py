#!/usr/bin/env python3
"""Dependency-free PNG reader for the verification harness.

`simctl io ... screenshot` writes 8-bit non-interlaced PNGs (RGBA or RGB);
that is the only shape this module decodes. Everything the harness needs sits
on top of it: per-column colour statistics, hue keying, and the "is this the
app's frame or still the launch screen?" readiness check `capture.sh` polls
with.

CLI:
    pngframe.py content-check <png>   exit 0 when the frame shows app content
    pngframe.py info <png>            width/height/colour summary as JSON
    pngframe.py diff <a> <b>          pixel difference between two frames
"""

from __future__ import annotations

import json
import struct
import sys
import zlib

PNG_SIGNATURE = b"\x89PNG\r\n\x1a\n"
_CHANNELS = {0: 1, 2: 3, 4: 2, 6: 4}

# A frame still showing the launch screen is pure greyscale; every card
# artwork is a saturated gradient. `chroma` (max - min channel) separates the
# two with a wide margin, so readiness never depends on a timing guess.
CONTENT_MIN_CHROMA = 6
CONTENT_MIN_FRACTION = 0.25
CONTENT_ROWS = 1000


class Frame:
    """An RGBA image held as one `bytes` object per row."""

    def __init__(self, width: int, height: int, rows: list[bytes]) -> None:
        self.width = width
        self.height = height
        self.rows = rows

    @property
    def decoded_height(self) -> int:
        return len(self.rows)

    def pixel(self, x: int, y: int) -> tuple[int, int, int]:
        row = self.rows[y]
        i = x * 4
        return row[i], row[i + 1], row[i + 2]

    def row_sequence(self, top: float, bottom: float, step: int) -> range:
        """Sampled row indices between two fractions of the image height."""
        first = max(0, int(top * self.height))
        last = min(self.decoded_height, int(bottom * self.height))
        return range(first, last, step)


def read_png(path: str, max_rows: int | None = None) -> Frame:
    """Decodes `path` into a `Frame`, optionally stopping after `max_rows`.

    Rows are defiltered in order (Up/Average/Paeth all read the previous row),
    so `max_rows` is the only way to pay less than the full image.
    """
    with open(path, "rb") as handle:
        raw = handle.read()
    if raw[:8] != PNG_SIGNATURE:
        raise ValueError(f"{path}: not a PNG")

    width = height = colour_type = bit_depth = interlace = 0
    compressed = bytearray()
    pos = 8
    while pos + 8 <= len(raw):
        (length,) = struct.unpack_from(">I", raw, pos)
        kind = raw[pos + 4:pos + 8]
        body = raw[pos + 8:pos + 8 + length]
        if kind == b"IHDR":
            width, height, bit_depth, colour_type, _, _, interlace = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            compressed += body
        elif kind == b"IEND":
            break
        pos += 12 + length

    if bit_depth != 8 or interlace != 0 or colour_type not in (2, 6):
        raise ValueError(f"{path}: unsupported PNG (depth {bit_depth}, type {colour_type}, interlace {interlace})")

    samples = _CHANNELS[colour_type]
    stride = width * samples
    data = zlib.decompress(bytes(compressed))
    wanted = height if max_rows is None else min(height, max_rows)

    rows: list[bytes] = []
    previous = bytearray(stride)
    offset = 0
    for _ in range(wanted):
        line = bytearray(data[offset + 1:offset + 1 + stride])
        _unfilter(data[offset], line, previous, samples, stride)
        offset += stride + 1
        rows.append(_as_rgba(line, width, samples))
        previous = line
    return Frame(width, height, rows)


def write_png(path: str, frame: Frame) -> None:
    """Writes a `Frame` back out as an unfiltered 8-bit RGBA PNG."""
    body = bytearray()
    for row in frame.rows:
        body += b"\x00" + row
    chunks = [
        _chunk(b"IHDR", struct.pack(">IIBBBBB", frame.width, frame.decoded_height, 8, 6, 0, 0, 0)),
        _chunk(b"IDAT", zlib.compress(bytes(body), 6)),
        _chunk(b"IEND", b""),
    ]
    with open(path, "wb") as handle:
        handle.write(PNG_SIGNATURE + b"".join(chunks))


def _chunk(kind: bytes, body: bytes) -> bytes:
    return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF)


def _unfilter(kind: int, line: bytearray, previous: bytearray, bpp: int, stride: int) -> None:
    if kind == 0:
        return
    if kind == 1:
        for i in range(bpp, stride):
            line[i] = (line[i] + line[i - bpp]) & 0xFF
    elif kind == 2:
        for i in range(stride):
            line[i] = (line[i] + previous[i]) & 0xFF
    elif kind == 3:
        for i in range(stride):
            left = line[i - bpp] if i >= bpp else 0
            line[i] = (line[i] + ((left + previous[i]) >> 1)) & 0xFF
    elif kind == 4:
        for i in range(stride):
            left = line[i - bpp] if i >= bpp else 0
            up = previous[i]
            corner = previous[i - bpp] if i >= bpp else 0
            estimate = left + up - corner
            da, db, dc = abs(estimate - left), abs(estimate - up), abs(estimate - corner)
            if da <= db and da <= dc:
                nearest = left
            elif db <= dc:
                nearest = up
            else:
                nearest = corner
            line[i] = (line[i] + nearest) & 0xFF
    else:
        raise ValueError(f"unknown PNG filter {kind}")


def _as_rgba(line: bytearray, width: int, samples: int) -> bytes:
    if samples == 4:
        return bytes(line)
    out = bytearray(width * 4)
    for x in range(width):
        out[x * 4:x * 4 + 3] = line[x * 3:x * 3 + 3]
        out[x * 4 + 3] = 0xFF
    return bytes(out)


# MARK: - Colour helpers


def chroma(rgb: tuple[int, int, int]) -> int:
    return max(rgb) - min(rgb)


def hue(rgb: tuple[int, int, int]) -> float | None:
    """Hue in [0, 1) on the same wheel SwiftUI's `Color(hue:...)` uses."""
    red, green, blue = rgb
    high, low = max(rgb), min(rgb)
    span = high - low
    if span == 0:
        return None
    if high == red:
        angle = ((green - blue) / span) % 6
    elif high == green:
        angle = (blue - red) / span + 2
    else:
        angle = (red - green) / span + 4
    return (angle / 6) % 1.0


def hue_distance(left: float, right: float) -> float:
    """Distance on the hue circle, in [0, 0.5]."""
    gap = abs(left - right) % 1.0
    return min(gap, 1.0 - gap)


def content_fraction(frame: Frame) -> float:
    """Share of sampled pixels carrying real colour rather than grey."""
    coloured = total = 0
    for y in range(0, frame.decoded_height, 9):
        row = frame.rows[y]
        for x in range(0, frame.width, 7):
            i = x * 4
            pixel = (row[i], row[i + 1], row[i + 2])
            total += 1
            if chroma(pixel) >= CONTENT_MIN_CHROMA:
                coloured += 1
    return coloured / total if total else 0.0


def pixel_diff(left: Frame, right: Frame) -> dict:
    """Counts differing pixels between two decoded frames."""
    if (left.width, left.height) != (right.width, right.height):
        return {"differing_pixels": -1, "max_channel_delta": -1, "detail": "size mismatch"}
    differing = 0
    worst = 0
    for y in range(left.decoded_height):
        a, b = left.rows[y], right.rows[y]
        if a == b:
            continue
        for x in range(left.width):
            i = x * 4
            if a[i:i + 3] != b[i:i + 3]:
                differing += 1
                worst = max(worst, max(abs(a[i + c] - b[i + c]) for c in range(3)))
    return {"differing_pixels": differing, "max_channel_delta": worst}


def main(argv: list[str]) -> int:
    command = argv[1] if len(argv) > 1 else ""
    if command == "content-check" and len(argv) == 3:
        frame = read_png(argv[2], max_rows=CONTENT_ROWS)
        return 0 if content_fraction(frame) >= CONTENT_MIN_FRACTION else 1
    if command == "info" and len(argv) == 3:
        frame = read_png(argv[2])
        print(json.dumps({
            "width": frame.width,
            "height": frame.height,
            "content_fraction": round(content_fraction(frame), 4),
        }))
        return 0
    if command == "diff" and len(argv) == 4:
        result = pixel_diff(read_png(argv[2]), read_png(argv[3]))
        print(json.dumps(result))
        return 0 if result["differing_pixels"] == 0 else 1
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
