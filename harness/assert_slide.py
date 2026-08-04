#!/usr/bin/env python3
"""Geometric assertions on a scrubbed frame of the current plain slide.

The strip lays deck `i` at screen offset `-p·W` and its neighbour one screen
width further along (`StoriesView.strip`), so at progress `p` the vertical
content boundary sits at

    x = (1 − p)·W    for p > 0   (deck i on the left, deck i+1 on the right)
    x = (−p)·W       for p < 0   (deck i−1 on the left, deck i on the right)

and at `p ∈ {0, ±1}` a single deck fills the screen edge to edge.

Deck identity is read from the artwork code: `CardArtwork` paints every layer
from `Deck.hue` plus a per-shade offset of 0 … 0.07, walking a further
`0.06 · ratio` along the wheel as the deck progresses. The scrub hook always
poses card 1 (`ratio = 0`), so each deck occupies a narrow, disjoint hue arc.

Usage:
    assert_slide.py --deck <i> --progress <p> [--json out.json] <frame.png>

Exit status is 0 when every check passes, 1 otherwise; the JSON verdict goes
to stdout either way.
"""

from __future__ import annotations

import argparse
import json
import math
import sys

from pngframe import Frame, chroma, hue, hue_distance, read_png

# Base hues of `Deck.sample`, in deck order.
DECK_HUES = [0.56, 0.07, 0.37, 0.71, 0.93]
# Middle of the 0 … 0.07 shade offset `CardArtwork` spreads a deck over.
SHADE_OFFSET = 0.035

# Rows sampled for every column statistic: below the chrome, above the very
# bottom edge, so neither the caption nor a rounded corner skews a column.
SAMPLE_TOP = 0.16
SAMPLE_BOTTOM = 0.97
SAMPLE_STEP = 13

# A hard cut between two artworks towers over the gradients' own gradient.
MIN_SEAM_CONTRAST = 8.0
# Hue keying is only trusted on reasonably saturated pixels.
MIN_KEYING_CHROMA = 10
# Columns this close to the seam may be an antialiased blend of both decks.
SEAM_BLEND_PX = 2
# A column whose hue sits further than this from every deck is not a card.
MAX_KEYING_DISTANCE = 0.06


class Check:
    def __init__(self, name: str, passed: bool, detail: str) -> None:
        self.name = name
        self.passed = passed
        self.detail = detail

    def as_dict(self) -> dict:
        return {"name": self.name, "pass": self.passed, "detail": self.detail}


def column_means(frame: Frame) -> list[tuple[float, float, float]]:
    """Mean RGB of every column over the sampled rows."""
    rows = list(frame.row_sequence(SAMPLE_TOP, SAMPLE_BOTTOM, SAMPLE_STEP))
    totals = [[0, 0, 0] for _ in range(frame.width)]
    for y in rows:
        row = frame.rows[y]
        for x in range(frame.width):
            i = x * 4
            channel = totals[x]
            channel[0] += row[i]
            channel[1] += row[i + 1]
            channel[2] += row[i + 2]
    count = len(rows)
    return [(c[0] / count, c[1] / count, c[2] / count) for c in totals]


def column_deltas(means: list[tuple[float, float, float]]) -> list[float]:
    """L1 colour distance between each column and the one to its left."""
    deltas = [0.0]
    for x in range(1, len(means)):
        left, right = means[x - 1], means[x]
        deltas.append(sum(abs(a - b) for a, b in zip(left, right)))
    return deltas


def locate_seam(deltas: list[float]) -> tuple[float, float, float]:
    """Sub-pixel seam position, its jump size and its contrast over the noise.

    `deltas[x]` is the jump between columns `x-1` and `x`, so index `x` already
    is the boundary's pixel-edge coordinate; the peak is refined with the
    centroid of its immediate neighbourhood to survive an antialiased column.
    """
    peak = max(range(1, len(deltas)), key=lambda x: deltas[x])
    ordered = sorted(deltas[1:])
    median = ordered[len(ordered) // 2]
    floor = 0.5 * deltas[peak]
    weighted = total = 0.0
    for x in range(max(1, peak - 2), min(len(deltas), peak + 3)):
        weight = max(0.0, deltas[x] - floor)
        weighted += weight * x
        total += weight
    position = weighted / total if total else float(peak)
    contrast = deltas[peak] / median if median > 0 else math.inf
    return position, deltas[peak], contrast


def column_hues(frame: Frame) -> list[float | None]:
    """Chroma-weighted circular mean hue of every single column.

    Per-column rather than per-band, because the boundary checks have to be
    able to see one stray column of a neighbouring deck.
    """
    sin_total = [0.0] * frame.width
    cos_total = [0.0] * frame.width
    weight_total = [0.0] * frame.width
    for y in frame.row_sequence(SAMPLE_TOP, SAMPLE_BOTTOM, SAMPLE_STEP):
        row = frame.rows[y]
        for x in range(frame.width):
            i = x * 4
            pixel = (row[i], row[i + 1], row[i + 2])
            weight = chroma(pixel)
            if weight < MIN_KEYING_CHROMA:
                continue
            angle = hue(pixel)
            if angle is None:
                continue
            radians = 2 * math.pi * angle
            sin_total[x] += weight * math.sin(radians)
            cos_total[x] += weight * math.cos(radians)
            weight_total[x] += weight
    return [
        None if weight_total[x] == 0 else (math.atan2(sin_total[x], cos_total[x]) / (2 * math.pi)) % 1.0
        for x in range(frame.width)
    ]


def key_columns(hues: list[float | None], first: int, last: int) -> dict:
    """Keys columns [first, last) to decks and summarises the outcome."""
    counts: dict[int | None, int] = {}
    worst_distance = 0.0
    for x in range(first, last):
        deck, distance = classify_deck(hues[x])
        counts[deck] = counts.get(deck, 0) + 1
        worst_distance = max(worst_distance, min(distance, 1.0))
    return {
        "columns": last - first,
        "decks": counts,
        "majority_deck": max(counts, key=lambda deck: counts[deck]) if counts else None,
        "worst_hue_distance": round(worst_distance, 4),
    }


def stray_columns(hues: list[float | None], first: int, last: int, expected: int) -> list[int]:
    """Columns in [first, last) that do not key `expected`."""
    return [x for x in range(first, last) if classify_deck(hues[x])[0] != expected]


def classify_deck(measured: float | None) -> tuple[int | None, float]:
    """Nearest deck on the hue wheel, and the distance to it."""
    if measured is None:
        return None, math.inf
    scored = [(hue_distance(measured, base + SHADE_OFFSET), index) for index, base in enumerate(DECK_HUES)]
    distance, index = min(scored)
    return index, distance


def expected_layout(deck_index: int, progress: float, width: int) -> dict:
    """Which deck sits where, and where the boundary between them belongs."""
    if progress == 0:
        return {"resting_deck": deck_index, "boundary_px": None}
    if progress >= 1:
        return {"resting_deck": deck_index + 1, "boundary_px": None}
    if progress <= -1:
        return {"resting_deck": deck_index - 1, "boundary_px": None}
    if progress > 0:
        return {
            "left_deck": deck_index,
            "right_deck": deck_index + 1,
            "boundary_px": (1 - progress) * width,
        }
    return {
        "left_deck": deck_index - 1,
        "right_deck": deck_index,
        "boundary_px": -progress * width,
    }


def check_transition(frame: Frame, expected: dict, tolerance: float, hues, deltas) -> tuple[list[Check], dict]:
    position, jump, contrast = locate_seam(deltas)
    target = expected["boundary_px"]
    error = position - target

    seam = int(round(position))
    left = key_columns(hues, 0, max(1, seam - SEAM_BLEND_PX))
    right = key_columns(hues, min(frame.width - 1, seam + SEAM_BLEND_PX), frame.width)
    left_strays = stray_columns(hues, 0, max(1, seam - SEAM_BLEND_PX), expected["left_deck"])
    right_strays = stray_columns(hues, min(frame.width - 1, seam + SEAM_BLEND_PX), frame.width,
                                 expected["right_deck"])

    measured = {
        "boundary_px": round(position, 2),
        "boundary_error_px": round(error, 2),
        "seam_jump": round(jump, 2),
        "seam_contrast": round(contrast, 1),
        "left_face": left,
        "right_face": right,
    }
    checks = [
        Check(
            "seam_present",
            contrast >= MIN_SEAM_CONTRAST,
            f"seam jump {jump:.1f} is {contrast:.1f}x the median column step (min {MIN_SEAM_CONTRAST})",
        ),
        Check(
            "boundary_position",
            abs(error) <= tolerance,
            f"boundary at {position:.2f} px, expected {target:.2f} px "
            f"(error {error:+.2f} px, tolerance {tolerance:.1f} px)",
        ),
        Check(
            "left_content",
            not left_strays,
            f"all {left['columns']} columns left of the seam key deck {expected['left_deck']} "
            f"(worst hue distance {left['worst_hue_distance']})"
            if not left_strays else f"{len(left_strays)} stray columns, first at x={left_strays[0]}",
        ),
        Check(
            "right_content",
            not right_strays,
            f"all {right['columns']} columns right of the seam key deck {expected['right_deck']} "
            f"(worst hue distance {right['worst_hue_distance']})"
            if not right_strays else f"{len(right_strays)} stray columns, first at x={right_strays[0]}",
        ),
    ]
    return checks, measured


def check_resting(frame: Frame, expected: dict, hues, deltas) -> tuple[list[Check], dict]:
    """At `p ∈ {0, ±1}` one deck owns every column, edges included."""
    resting = expected["resting_deck"]
    position, jump, _ = locate_seam(deltas)
    summary = key_columns(hues, 0, frame.width)
    strays = stray_columns(hues, 0, frame.width, resting)

    measured = {
        "boundary_px": None,
        "largest_column_step": round(jump, 2),
        "largest_column_step_at_px": round(position, 2),
        "face": summary,
        "stray_columns": strays[:8],
    }
    checks = [
        Check(
            "single_deck_fills_screen",
            not strays,
            f"all {frame.width} columns key deck {resting}"
            if not strays else f"{len(strays)} columns key another deck, first at x={strays[0]}",
        ),
        Check(
            "hue_keying_confident",
            summary["worst_hue_distance"] <= MAX_KEYING_DISTANCE,
            f"worst column hue distance {summary['worst_hue_distance']} (max {MAX_KEYING_DISTANCE})",
        ),
    ]
    return checks, measured


def verify(path: str, deck_index: int, progress: float, tolerance: float) -> dict:
    frame = read_png(path)
    expected = expected_layout(deck_index, progress, frame.width)
    deltas = column_deltas(column_means(frame))
    hues = column_hues(frame)

    if expected["boundary_px"] is None:
        checks, measured = check_resting(frame, expected, hues, deltas)
    else:
        checks, measured = check_transition(frame, expected, tolerance, hues, deltas)

    return {
        "frame": path,
        "deck_index": deck_index,
        "progress": progress,
        "image": {"width": frame.width, "height": frame.height},
        "expected": expected,
        "measured": measured,
        "checks": [check.as_dict() for check in checks],
        "pass": all(check.passed for check in checks),
    }


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Assert the plain-slide geometry of a scrubbed frame.")
    parser.add_argument("frame")
    parser.add_argument("--deck", type=int, required=True, help="deck index the scrub hook was posed on")
    parser.add_argument("--progress", type=float, required=True, help="drag progress in [-1, 1]")
    parser.add_argument("--tolerance", type=float, default=3.0, help="boundary tolerance in pixels")
    parser.add_argument("--json", help="also write the verdict to this file")
    args = parser.parse_args(argv[1:])

    verdict = verify(args.frame, args.deck, args.progress, args.tolerance)
    rendered = json.dumps(verdict, indent=2)
    print(rendered)
    if args.json:
        with open(args.json, "w") as handle:
            handle.write(rendered + "\n")
    return 0 if verdict["pass"] else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
