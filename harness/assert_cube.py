#!/usr/bin/env python3
"""Geometric assertions on a scrubbed frame of the 3D cube transition.

Everything here derives from the model in `docs/cube-transition-spec.md` §2:
the two decks are faces of a cube of edge `W` rotating about the vertical
axis `(W/2, -W/2)`, projected from an eye at distance `D·W` (D = 3, pinned at
calibration). The seam between the faces is **not** linear in the drag
progress, the faces render as trapezoids letterboxed by black, and the frame
at `|p| = 0.5` is left-right symmetric.

Resting frames (`p ∈ {0, ±1}`) must be indistinguishable from the plain
deck: one deck keyed on every column, no letterbox, and near-identical to the
committed baseline capture — loose enough for the resampling of a 3D render
path held at rest, far too tight for a resting zoom, shift or dimming.

Content is checked against `harness/baseline/deck<i>_rest.png`: the exact
face-to-screen projection is inverted per column, so each screen column of a
face is compared to the very texture column it must display. That pins the
face's identity, its orientation (a mirrored face reverses the profile) and
its brightness (no dimming).

Usage:
    assert_cube.py --deck <i> --progress <p> [--mirror-of other.png]
                   [--baseline-dir DIR] [--json out.json] <frame.png>

Exit status is 0 when every check passes, 1 otherwise; the JSON verdict goes
to stdout either way.
"""

from __future__ import annotations

import argparse
import json
import math
import os
import sys

from assert_slide import (
    MAX_KEYING_DISTANCE,
    MIN_SEAM_CONTRAST,
    SEAM_BLEND_PX,
    Check,
    column_deltas,
    column_hues,
    column_means,
    key_columns,
    locate_seam,
    stray_columns,
)
from pngframe import Frame, hue_distance, pixel_diff, read_png

# Eye distance in units of W — spec §2, pinned at calibration (§7).
D = 3.0

# Frozen tolerances — spec §4.
SEAM_TOLERANCE = 3.0
PROFILE_TOLERANCE = 5.0
SYMMETRY_TOLERANCE = 3.0

# Identity bound for resting frames against the committed pre-transition
# baseline. Looser than the §4 capture-determinism bound on purpose: a
# correct implementation may keep the (compensated) 3D render path alive at
# rest, and its resampling was measured at ~3 % of pixels within 3 channel
# steps — while a resting zoom, shift or dimming moves most of the frame by
# far more than 8 steps.
REST_MAX_DIFF_FRACTION = 0.08
REST_MAX_CHANNEL_STEP = 8

# Columns sampled for the letterbox height profile, as fractions of the
# width. Symmetric pairs on purpose: the |p| = 0.5 symmetry check reuses them.
PROFILE_COLUMNS = [0.02, 0.10, 0.20, 0.30, 0.40, 0.60, 0.70, 0.80, 0.90, 0.98]

# Luma above which a pixel counts as face content rather than letterbox.
# The artwork's vignette is dark but never pure black; the letterbox is #000.
BAND_THRESHOLD = 4

# Texture sample points for the per-face content projection, away from the
# very edges (antialiased) and from the seam blend.
CONTENT_SAMPLES = [0.06 + 0.88 * i / 15 for i in range(16)]

# Calibrated on the reference captures (see the calibration record): a face
# matching its texture stays well under these; a mirrored face or a dimmed
# face lands far outside. The artwork's hue is too uniform across a card to
# betray a mirrored face, but its brightness profile is not: per-column luma
# is compared sample by sample (reference stays within [0.96, 1.06]) and as
# a profile correlation (reference ≥ 0.85, a mirrored face goes negative).
MAX_CONTENT_HUE_DISTANCE = 0.02
MIN_FACE_LUMA_RATIO = 0.85
MAX_FACE_LUMA_RATIO = 1.30
MIN_COLUMN_LUMA_RATIO = 0.90
MAX_COLUMN_LUMA_RATIO = 1.15
MIN_LUMA_CORRELATION = 0.6


# MARK: - Spec §2 model


def edge_points(phi: float) -> dict:
    """(x, z) of the three vertical edges A, B, C at angle phi, units of W."""
    c, s = math.cos(phi), math.sin(phi)
    return {
        "A": (0.5 * (1 - c - s), 0.5 * (c - s - 1)),
        "B": (0.5 * (1 + c - s), 0.5 * (s + c - 1)),
        "C": (0.5 * (1 + c + s), 0.5 * (s - c - 1)),
    }


def project(x: float, z: float) -> float:
    """Screen-plane projection, eye at (0.5, D), units of W."""
    return 0.5 + (x - 0.5) * D / (D - z)


def scale(z: float) -> float:
    """Projected height of an edge at depth z, in units of H."""
    return D / (D - z)


def face_point(phi: float, face: str, u: float) -> tuple[float, float]:
    """3D (x, z) of texture coordinate `u` on a face (0 = trailing edge)."""
    edges = edge_points(phi)
    (x0, z0), (x1, z1) = {
        "left": (edges["A"], edges["B"]),
        "right": (edges["B"], edges["C"]),
    }[face]
    return x0 + u * (x1 - x0), z0 + u * (z1 - z0)


def expected_profile(p: float, width: int, height: int):
    """Expected seam x (px) and y_top(x)/y_bottom(x) in px for progress p."""
    phi = math.radians(90 * abs(p))
    edges = edge_points(phi)
    mirror = p < 0

    def to_px(unit_x: float) -> float:
        if mirror:
            unit_x = 1 - unit_x
        return unit_x * width

    projected = []
    for name in ("A", "B", "C"):
        x, z = edges[name]
        margin = 0.5 * height * (1 - scale(z))
        projected.append((to_px(project(x, z)), margin))
    if mirror:
        projected = [(x, m) for x, m in reversed(projected)]

    (xa, ma), (xb, mb), (xc, mc) = projected
    seam_px = xb

    def interpolate(x, x0, m0, x1, m1):
        if x1 == x0:
            return m0
        return m0 + (m1 - m0) * (x - x0) / (x1 - x0)

    def y_top(x: float) -> float:
        if x <= seam_px:
            return max(0.0, interpolate(x, xa, ma, xb, mb))
        return max(0.0, interpolate(x, xb, mb, xc, mc))

    def y_bottom(x: float) -> float:
        return height - 1 - y_top(x)

    return seam_px, y_top, y_bottom


def texture_to_screen(p: float, face: str, u: float, width: int) -> float:
    """Screen x (px) showing texture column `u` of a face at progress p.

    `face` is "left"/"right" in screen order; at negative p the geometry is
    the forward frame mirrored, so faces and texture directions flip too.
    """
    phi = math.radians(90 * abs(p))
    if p >= 0:
        x, z = face_point(phi, face, u)
        return project(x, z) * width
    other = "right" if face == "left" else "left"
    x, z = face_point(phi, other, 1 - u)
    return (1 - project(x, z)) * width


# MARK: - Frame measurements


def band_profile(frame: Frame, fractions: list[float]) -> list[dict]:
    """(x, y_top, y_bottom) of the content band at each sampled column."""
    out = []
    for fraction in fractions:
        x = min(frame.width - 1, int(round(fraction * (frame.width - 1))))
        top = bottom = None
        for y in range(frame.decoded_height):
            if max(frame.pixel(x, y)) > BAND_THRESHOLD:
                top = y
                break
        for y in range(frame.decoded_height - 1, -1, -1):
            if max(frame.pixel(x, y)) > BAND_THRESHOLD:
                bottom = y
                break
        out.append({"x": x, "y_top": top, "y_bottom": bottom})
    return out


def column_luma(frame: Frame, x: int) -> float | None:
    """Mean luma of the face pixels (above the letterbox threshold) at x."""
    total = count = 0
    for y in range(0, frame.decoded_height, 7):
        r, g, b = frame.pixel(x, y)
        if max(r, g, b) <= BAND_THRESHOLD:
            continue
        total += 0.299 * r + 0.587 * g + 0.114 * b
        count += 1
    return total / count if count else None


def face_content(frame: Frame, baseline: Frame, hues, base_hues, p: float,
                 face: str, seam_px: float) -> dict:
    """Compare a face's columns against the texture columns they project."""
    distances = []
    luma_pairs = []
    for u in CONTENT_SAMPLES:
        screen_x = texture_to_screen(p, face, u, frame.width)
        x = int(round(screen_x))
        if not (0 <= x < frame.width) or abs(screen_x - seam_px) <= SEAM_BLEND_PX + 1:
            continue
        texture_x = min(baseline.width - 1, int(round(u * (baseline.width - 1))))
        measured, expected = hues[x], base_hues[texture_x]
        if measured is not None and expected is not None:
            distances.append(hue_distance(measured, expected))
        face_luma = column_luma(frame, x)
        texture_luma = column_luma(baseline, texture_x)
        if face_luma is not None and texture_luma:
            luma_pairs.append((face_luma, texture_luma))
    ratios = [f / t for f, t in luma_pairs]
    correlation = None
    if len(luma_pairs) >= 3:
        mf = sum(f for f, _ in luma_pairs) / len(luma_pairs)
        mt = sum(t for _, t in luma_pairs) / len(luma_pairs)
        cov = sum((f - mf) * (t - mt) for f, t in luma_pairs)
        var = (sum((f - mf) ** 2 for f, _ in luma_pairs)
               * sum((t - mt) ** 2 for _, t in luma_pairs))
        correlation = round(cov / math.sqrt(var), 3) if var > 0 else None
    return {
        "samples": len(distances),
        "mean_hue_distance": round(sum(distances) / len(distances), 4) if distances else None,
        "mean_luma_ratio": round(sum(ratios) / len(ratios), 3) if ratios else None,
        "column_luma_ratio_range": [round(min(ratios), 3), round(max(ratios), 3)] if ratios else None,
        "luma_correlation": correlation,
    }


# MARK: - Checks


def check_transition(frame: Frame, deck_index: int, p: float,
                     baselines: dict[int, Frame]) -> tuple[list[Check], dict]:
    seam_expected, y_top, y_bottom = expected_profile(p, frame.width, frame.height)
    deltas = column_deltas(column_means(frame))
    hues = column_hues(frame)
    position, jump, contrast = locate_seam(deltas)
    seam_error = position - seam_expected

    left_deck = deck_index if p > 0 else deck_index - 1
    right_deck = left_deck + 1
    seam = int(round(position))
    left_strays = stray_columns(hues, 0, max(1, seam - SEAM_BLEND_PX), left_deck)
    right_strays = stray_columns(hues, min(frame.width - 1, seam + SEAM_BLEND_PX),
                                 frame.width, right_deck)
    left_summary = key_columns(hues, 0, max(1, seam - SEAM_BLEND_PX))
    right_summary = key_columns(hues, min(frame.width - 1, seam + SEAM_BLEND_PX), frame.width)

    bands = band_profile(frame, PROFILE_COLUMNS)
    residuals = []
    for band in bands:
        if abs(band["x"] - seam_expected) < 4:
            continue
        residuals.append({
            "x": band["x"],
            "top_err": round(band["y_top"] - y_top(band["x"]), 1),
            "bottom_err": round(band["y_bottom"] - y_bottom(band["x"]), 1),
        })
    worst_profile = max(max(abs(r["top_err"]), abs(r["bottom_err"])) for r in residuals)

    measured = {
        "seam_px": round(position, 2),
        "seam_expected_px": round(seam_expected, 2),
        "seam_error_px": round(seam_error, 2),
        "seam_contrast": round(contrast, 1),
        "worst_profile_error_px": worst_profile,
        "left_face": left_summary,
        "right_face": right_summary,
    }
    checks = [
        Check(
            "seam_present",
            contrast >= MIN_SEAM_CONTRAST,
            f"seam jump {jump:.1f} is {contrast:.1f}x the median column step (min {MIN_SEAM_CONTRAST})",
        ),
        Check(
            "seam_position",
            abs(seam_error) <= SEAM_TOLERANCE,
            f"seam at {position:.2f} px, model {seam_expected:.2f} px "
            f"(error {seam_error:+.2f} px, tolerance {SEAM_TOLERANCE:.1f} px)",
        ),
        Check(
            "edge_profile",
            worst_profile <= PROFILE_TOLERANCE,
            f"worst letterbox residual {worst_profile:.1f} px over {len(residuals)} columns "
            f"(tolerance {PROFILE_TOLERANCE:.1f} px)",
        ),
        Check(
            "left_content",
            not left_strays,
            f"all columns left of the seam key deck {left_deck}"
            if not left_strays else f"{len(left_strays)} stray columns, first at x={left_strays[0]}",
        ),
        Check(
            "right_content",
            not right_strays,
            f"all columns right of the seam key deck {right_deck}"
            if not right_strays else f"{len(right_strays)} stray columns, first at x={right_strays[0]}",
        ),
    ]

    for side, deck in (("left", left_deck), ("right", right_deck)):
        baseline = baselines.get(deck)
        if baseline is None:
            checks.append(Check(f"{side}_projection", False,
                                f"no baseline capture for deck {deck}"))
            continue
        base_hues = column_hues(baseline)
        content = face_content(frame, baseline, hues, base_hues, p, side, position)
        measured[f"{side}_projection"] = content
        distance, ratio = content["mean_hue_distance"], content["mean_luma_ratio"]
        checks.append(Check(
            f"{side}_projection",
            distance is not None and distance <= MAX_CONTENT_HUE_DISTANCE,
            f"mean hue distance to deck {deck}'s texture {distance} over "
            f"{content['samples']} projected samples (max {MAX_CONTENT_HUE_DISTANCE})",
        ))
        checks.append(Check(
            f"{side}_no_dimming",
            ratio is not None and MIN_FACE_LUMA_RATIO <= ratio <= MAX_FACE_LUMA_RATIO,
            f"face luma is {ratio}x the texture's "
            f"(allowed {MIN_FACE_LUMA_RATIO}-{MAX_FACE_LUMA_RATIO})",
        ))
        span = content["column_luma_ratio_range"]
        correlation = content["luma_correlation"]
        checks.append(Check(
            f"{side}_texture_match",
            span is not None and correlation is not None
            and MIN_COLUMN_LUMA_RATIO <= span[0] and span[1] <= MAX_COLUMN_LUMA_RATIO
            and correlation >= MIN_LUMA_CORRELATION,
            f"per-column luma ratios {span}, profile correlation {correlation} "
            f"(need [{MIN_COLUMN_LUMA_RATIO}, {MAX_COLUMN_LUMA_RATIO}] and ≥ {MIN_LUMA_CORRELATION})",
        ))

    if abs(abs(p) - 0.5) < 1e-9:
        asymmetry = 0.0
        half = len(bands) // 2
        for i in range(half):
            left_band, right_band = bands[i], bands[-1 - i]
            asymmetry = max(
                asymmetry,
                abs(left_band["y_top"] - right_band["y_top"]),
                abs(left_band["y_bottom"] - right_band["y_bottom"]),
            )
        measured["symmetry_error_px"] = asymmetry
        checks.append(Check(
            "symmetry",
            asymmetry <= SYMMETRY_TOLERANCE,
            f"worst left-right letterbox asymmetry {asymmetry:.1f} px "
            f"(tolerance {SYMMETRY_TOLERANCE:.1f} px)",
        ))

    return checks, measured


def check_resting(frame: Frame, resting_deck: int,
                  baselines: dict[int, Frame]) -> tuple[list[Check], dict]:
    """At `p ∈ {0, ±1}` the frame is exactly the plain resting deck."""
    hues = column_hues(frame)
    summary = key_columns(hues, 0, frame.width)
    strays = stray_columns(hues, 0, frame.width, resting_deck)
    bands = band_profile(frame, PROFILE_COLUMNS)
    worst_letterbox = max(
        max(band["y_top"], frame.height - 1 - band["y_bottom"]) for band in bands
    )

    measured = {"face": summary, "stray_columns": strays[:8],
                "worst_letterbox_px": worst_letterbox}
    checks = [
        Check(
            "single_deck_fills_screen",
            not strays,
            f"all {frame.width} columns key deck {resting_deck}"
            if not strays else f"{len(strays)} columns key another deck, first at x={strays[0]}",
        ),
        Check(
            "hue_keying_confident",
            summary["worst_hue_distance"] <= MAX_KEYING_DISTANCE,
            f"worst column hue distance {summary['worst_hue_distance']} (max {MAX_KEYING_DISTANCE})",
        ),
        Check(
            "full_bleed",
            worst_letterbox <= 1,
            f"content reaches the frame edges (worst margin {worst_letterbox} px)",
        ),
    ]

    baseline = baselines.get(resting_deck)
    if baseline is None:
        checks.append(Check("rest_identity", False,
                            f"no baseline capture for deck {resting_deck}"))
    else:
        diff = pixel_diff(frame, baseline)
        budget = int(REST_MAX_DIFF_FRACTION * frame.width * frame.height)
        measured["baseline_diff"] = diff
        checks.append(Check(
            "rest_identity",
            0 <= diff["differing_pixels"] <= budget
            and diff["max_channel_delta"] <= REST_MAX_CHANNEL_STEP,
            f"{diff['differing_pixels']} pixels differ from the committed resting capture "
            f"(≤ {budget} allowed), worst channel step {diff['max_channel_delta']} "
            f"(≤ {REST_MAX_CHANNEL_STEP})",
        ))
    return checks, measured


def check_mirror_pair(frame: Frame, other: Frame) -> tuple[list[Check], dict]:
    """Forward at p and backward at −p must be geometric mirrors."""
    seam_a = locate_seam(column_deltas(column_means(frame)))[0]
    seam_b = locate_seam(column_deltas(column_means(other)))[0]
    seam_gap = abs((frame.width - seam_b) - seam_a)

    bands_a = band_profile(frame, PROFILE_COLUMNS)
    bands_b = band_profile(other, PROFILE_COLUMNS)
    profile_gap = 0.0
    for band_a, band_b in zip(bands_a, reversed(bands_b)):
        profile_gap = max(
            profile_gap,
            abs(band_a["y_top"] - band_b["y_top"]),
            abs(band_a["y_bottom"] - band_b["y_bottom"]),
        )

    measured = {"seam_mirror_gap_px": round(seam_gap, 2),
                "profile_mirror_gap_px": profile_gap}
    checks = [
        Check(
            "mirror_seam",
            seam_gap <= SYMMETRY_TOLERANCE,
            f"seams sit {seam_gap:.2f} px off perfect mirror positions "
            f"(tolerance {SYMMETRY_TOLERANCE:.1f} px)",
        ),
        Check(
            "mirror_profile",
            profile_gap <= SYMMETRY_TOLERANCE,
            f"letterbox profiles differ by {profile_gap:.1f} px under mirroring "
            f"(tolerance {SYMMETRY_TOLERANCE:.1f} px)",
        ),
    ]
    return checks, measured


# MARK: - Entry point


def load_baselines(directory: str) -> dict[int, Frame]:
    baselines = {}
    if os.path.isdir(directory):
        for name in os.listdir(directory):
            if name.startswith("deck") and name.endswith("_rest.png"):
                baselines[int(name[4:-9])] = read_png(os.path.join(directory, name))
    return baselines


def verify(path: str, deck_index: int, progress: float,
           baseline_dir: str, mirror_of: str | None = None) -> dict:
    frame = read_png(path)
    baselines = load_baselines(baseline_dir)

    if progress == 0 or abs(progress) >= 1:
        resting = deck_index if progress == 0 else deck_index + (1 if progress > 0 else -1)
        checks, measured = check_resting(frame, resting, baselines)
    else:
        checks, measured = check_transition(frame, deck_index, progress, baselines)

    if mirror_of:
        mirror_checks, mirror_measured = check_mirror_pair(frame, read_png(mirror_of))
        checks += mirror_checks
        measured["mirror_pair"] = mirror_measured

    return {
        "frame": path,
        "deck_index": deck_index,
        "progress": progress,
        "image": {"width": frame.width, "height": frame.height},
        "measured": measured,
        "checks": [check.as_dict() for check in checks],
        "pass": all(check.passed for check in checks),
    }


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Assert the cube geometry of a scrubbed frame.")
    parser.add_argument("frame")
    parser.add_argument("--deck", type=int, required=True, help="deck index the scrub hook was posed on")
    parser.add_argument("--progress", type=float, required=True, help="drag progress in [-1, 1]")
    parser.add_argument("--mirror-of", help="frame at the opposite progress, for the mirror-pair check")
    parser.add_argument("--baseline-dir",
                        default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "baseline"),
                        help="directory of committed resting captures")
    parser.add_argument("--json", help="also write the verdict to this file")
    args = parser.parse_args(argv[1:])

    verdict = verify(args.frame, args.deck, args.progress, args.baseline_dir, args.mirror_of)
    rendered = json.dumps(verdict, indent=2)
    print(rendered)
    if args.json:
        with open(args.json, "w") as handle:
            handle.write(rendered + "\n")
    return 0 if verdict["pass"] else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
