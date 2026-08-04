#!/usr/bin/env python3
"""Negative controls for `assert_slide.py`.

A verification harness that only ever passes proves nothing, so this replays
the captured frames against wrong expectations — and against a frame doctored
to hide exactly one column of a neighbouring deck — and requires every one of
them to be rejected.

Usage:  selftest.py [frames-dir]      (default: harness/frames)
"""

from __future__ import annotations

import os
import sys
import tempfile

from assert_slide import verify
from pngframe import Frame, read_png, write_png

TOLERANCE = 3.0


def sliver_frame(resting: Frame, neighbour: Frame, column: int) -> Frame:
    """Copies one column of `neighbour` over `resting` — the thinnest possible
    leak of an adjacent deck into a frame that should be edge-to-edge."""
    rows = []
    for y in range(resting.decoded_height):
        row = bytearray(resting.rows[y])
        i = column * 4
        row[i:i + 4] = neighbour.rows[y][i:i + 4]
        rows.append(bytes(row))
    return Frame(resting.width, resting.height, rows)


def main(argv: list[str]) -> int:
    frames = argv[1] if len(argv) > 1 else os.path.join(os.path.dirname(__file__), "frames")
    path = lambda name: os.path.join(frames, name)

    controls = [
        ("wrong progress", path("deck1_p0_5_a.png"), 1, 0.25),
        ("wrong deck", path("deck1_p0_5_a.png"), 2, 0.5),
        ("transition posed as resting", path("deck1_p0_25_a.png"), 1, 0.0),
        ("resting posed as transition", path("deck1_p0_a.png"), 1, 0.5),
        ("backward frame read as forward", path("deck1_pm0_5_a.png"), 1, 0.5),
    ]

    failures = 0
    for label, frame_path, deck, progress in controls:
        verdict = verify(frame_path, deck, progress, TOLERANCE)
        rejected = not verdict["pass"]
        broken = [check["name"] for check in verdict["checks"] if not check["pass"]]
        print(f"{'ok  ' if rejected else 'MISS'} {label:34} rejected_by={broken}")
        failures += 0 if rejected else 1

    resting = read_png(path("deck1_p0_a.png"))
    neighbour = read_png(path("deck1_p1_a.png"))
    with tempfile.TemporaryDirectory() as work:
        for column in (0, resting.width - 1, resting.width // 2):
            doctored = os.path.join(work, f"sliver_{column}.png")
            write_png(doctored, sliver_frame(resting, neighbour, column))
            verdict = verify(doctored, 1, 0.0, TOLERANCE)
            rejected = not verdict["pass"]
            broken = [check["name"] for check in verdict["checks"] if not check["pass"]]
            print(f"{'ok  ' if rejected else 'MISS'} {'one neighbour column at x=' + str(column):34} rejected_by={broken}")
            failures += 0 if rejected else 1

    print("selftest:", "PASS" if failures == 0 else f"FAIL ({failures} controls slipped through)")
    return 0 if failures == 0 else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
