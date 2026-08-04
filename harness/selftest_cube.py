#!/usr/bin/env python3
"""Negative controls for `assert_cube.py`.

`selftest.py` proves the slide assertions reject wrong frames; this does the
same for the cube geometry — without needing a cube implementation to
capture from. The spec's model (§2) is executable, so the controls are
*rendered*: the committed baseline captures provide each deck's texture, and
every control frame is synthesized by projecting those textures through a
geometry — the correct one, or a canonical wrong one:

- **door swing** — each face hinges on its own screen edge instead of the
  shared cube axis: the projected faces meet nowhere near the model's seam.
- **mirrored face** — correct geometry, incoming texture flipped.
- **no perspective** — orthographic projection: linear-ish seam, no
  letterbox trapezoids.
- **plain slide** — the transition the task is asked to replace.
- **zoom at rest** — a resting frame scaled up around its center.
- **dimmed faces** — correct geometry at 70 % brightness.

The correct rendering must PASS (the model round-trips through the renderer
and the assertions); every wrong frame, and the right frame posed with wrong
expectations, must be rejected.

Usage:  selftest_cube.py [baseline-dir]      (default: harness/baseline)
"""

from __future__ import annotations

import math
import os
import sys
import tempfile

from assert_cube import D, edge_points, project, scale, verify
from pngframe import Frame, read_png, write_png

DECK_LEFT = 1
DECK_RIGHT = 2


# MARK: - Synthetic rendering


def resample_column(texture: Frame, texture_x: int, height: int, z: float,
                    dim: float = 1.0) -> list[bytes]:
    """One screen column showing a texture column at depth z, letterboxed."""
    factor = scale(z)
    band = int(round(height * factor))
    top = (height - band) // 2
    column = []
    for y in range(height):
        v = y - top
        if 0 <= v < band:
            ty = min(texture.decoded_height - 1, int(v / factor))
            r, g, b = texture.pixel(texture_x, ty)
            column.append(bytes((int(r * dim), int(g * dim), int(b * dim), 255)))
        else:
            column.append(b"\x00\x00\x00\xff")
    return column


def render(width: int, height: int, faces: list[dict]) -> Frame:
    """Composite face columns over black; later faces win overlaps."""
    columns: list[list[bytes] | None] = [None] * width
    for face in faces:
        texture, mirror, dim = face["texture"], face.get("mirror", False), face.get("dim", 1.0)
        for x in range(width):
            u = face["screen_to_u"](x)
            if u is None:
                continue
            tx = int(round(u * (texture.width - 1)))
            if mirror:
                tx = texture.width - 1 - tx
            columns[x] = resample_column(texture, tx, height, face["depth"](u), dim)
    rows = []
    for y in range(height):
        row = bytearray()
        for x in range(width):
            row += columns[x][y] if columns[x] else b"\x00\x00\x00\xff"
        rows.append(bytes(row))
    return Frame(width, height, rows)


def projective_face(x0: float, z0: float, x1: float, z1: float) -> dict:
    """screen_to_u / depth maps for a planar face between two 3D edges."""

    def screen_to_u(x_px_over_w: float) -> float | None:
        lo, hi = 0.0, 1.0
        a = project(x0, z0)
        b = project(x1, z1)
        if not (min(a, b) - 1e-9 <= x_px_over_w <= max(a, b) + 1e-9):
            return None
        for _ in range(40):
            mid = (lo + hi) / 2
            value = project(x0 + mid * (x1 - x0), z0 + mid * (z1 - z0))
            if (value < x_px_over_w) == (a < b):
                lo = mid
            else:
                hi = mid
        return (lo + hi) / 2

    def depth(u: float) -> float:
        return z0 + u * (z1 - z0)

    return {"screen_to_u": screen_to_u, "depth": depth}


def with_width(face: dict, width: int, texture: Frame, **extra) -> dict:
    inner = face["screen_to_u"]
    return {"texture": texture,
            "screen_to_u": lambda x: inner(x / width),
            "depth": face["depth"], **extra}


def cube_faces(p: float, width: int, left: Frame, right: Frame, **extra) -> list[dict]:
    edges = edge_points(math.radians(90 * p))
    (xa, za), (xb, zb), (xc, zc) = edges["A"], edges["B"], edges["C"]
    return [
        with_width(projective_face(xa, za, xb, zb), width, left),
        with_width(projective_face(xb, zb, xc, zc), width, right, **extra),
    ]


def door_faces(p: float, width: int, left: Frame, right: Frame) -> list[dict]:
    """Each face hinges on its own screen edge — no shared axis, no offset."""
    phi = math.radians(90 * p)
    c, s = math.cos(phi), math.sin(phi)
    return [
        with_width(projective_face(0.0, 0.0, c, -s), width, left),
        with_width(projective_face(1.0 - c, -s, 1.0, 0.0), width, right),
    ]


def ortho_faces(p: float, width: int, left: Frame, right: Frame) -> list[dict]:
    """Same edges, no perspective: flat faces, linear-in-cos seam."""
    edges = edge_points(math.radians(90 * p))
    (xa, _), (xb, _), (xc, _) = edges["A"], edges["B"], edges["C"]

    def affine(x0, x1):
        def screen_to_u(x):
            if not (min(x0, x1) <= x <= max(x0, x1)):
                return None
            return (x - x0) / (x1 - x0)
        return {"screen_to_u": screen_to_u, "depth": lambda u: 0.0}

    return [with_width(affine(xa, xb), width, left),
            with_width(affine(xb, xc), width, right)]


def slide_faces(p: float, width: int, left: Frame, right: Frame) -> list[dict]:
    seam = 1.0 - p

    def shifted(offset):
        def screen_to_u(x):
            u = x - offset
            return u if 0.0 <= u <= 1.0 else None
        return {"screen_to_u": screen_to_u, "depth": lambda u: 0.0}

    return [with_width(shifted(-p), width, left),
            with_width(shifted(seam), width, right)]


def zoomed(frame: Frame, factor: float) -> Frame:
    """The frame scaled up about its center — the resting-zoom bug."""
    rows = []
    for y in range(frame.decoded_height):
        sy = min(frame.decoded_height - 1,
                 max(0, int(round((y - frame.height / 2) / factor + frame.height / 2))))
        source = frame.rows[sy]
        row = bytearray()
        for x in range(frame.width):
            sx = min(frame.width - 1,
                     max(0, int(round((x - frame.width / 2) / factor + frame.width / 2))))
            row += source[sx * 4:sx * 4 + 4]
        rows.append(bytes(row))
    return Frame(frame.width, frame.height, rows)


# MARK: - Controls


def main(argv: list[str]) -> int:
    baseline_dir = argv[1] if len(argv) > 1 else os.path.join(os.path.dirname(__file__), "baseline")
    left = read_png(os.path.join(baseline_dir, f"deck{DECK_LEFT}_rest.png"))
    right = read_png(os.path.join(baseline_dir, f"deck{DECK_RIGHT}_rest.png"))
    width, height = left.width, left.decoded_height

    p = 0.25
    controls = [
        ("correct cube frame", cube_faces(p, width, left, right), p, True),
        ("correct frame, wrong progress", cube_faces(0.5, width, left, right), p, False),
        ("correct frame, backward posed as forward",
         cube_faces(p, width, left, right), -p, False),
        ("door swing (hinges on screen edges)", door_faces(p, width, left, right), p, False),
        ("mirrored incoming face",
         cube_faces(p, width, left, right, mirror=True), p, False),
        ("no perspective (orthographic)", ortho_faces(p, width, left, right), p, False),
        ("plain slide", slide_faces(p, width, left, right), p, False),
        ("dimmed faces",
         [dict(face, dim=0.7) for face in cube_faces(p, width, left, right)], p, False),
    ]

    failures = 0
    with tempfile.TemporaryDirectory() as work:
        for index, (label, faces, posed_p, should_pass) in enumerate(controls):
            path = os.path.join(work, f"control_{index}.png")
            write_png(path, render(width, height, faces))
            verdict = verify(path, DECK_LEFT, posed_p, baseline_dir)
            ok = verdict["pass"] == should_pass
            broken = [c["name"] for c in verdict["checks"] if not c["pass"]]
            outcome = "accepted" if verdict["pass"] else f"rejected_by={broken}"
            print(f"{'ok  ' if ok else 'MISS'} {label:42} {outcome}")
            failures += 0 if ok else 1

        rest_path = os.path.join(work, "zoom_rest.png")
        write_png(rest_path, zoomed(left, 1.083))
        verdict = verify(rest_path, DECK_LEFT, 0.0, baseline_dir)
        broken = [c["name"] for c in verdict["checks"] if not c["pass"]]
        ok = not verdict["pass"]
        print(f"{'ok  ' if ok else 'MISS'} {'zoom at rest (8.3 %)':42} "
              f"{'rejected_by=' + str(broken) if broken else 'accepted'}")
        failures += 0 if ok else 1

    print("selftest_cube:", "PASS" if failures == 0 else f"FAIL ({failures} controls slipped through)")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
