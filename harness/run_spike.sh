#!/usr/bin/env bash
#
# harness/run_spike.sh
#
# The full deterministic loop of docs/spike-scrub-brief.md §4: for each
# progress value, capture the frame twice, byte-compare the two captures,
# assert the slide geometry on the first, and write a downscaled sample.
#
# Outputs:
#   harness/frames/            full-resolution captures (gitignored)
#   harness/frames-sample/     downscaled samples + verdicts.json (committed)

set -euo pipefail

HARNESS_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HARNESS_DIR/.." && pwd)
FRAMES="$HARNESS_DIR/frames"
SAMPLES="$HARNESS_DIR/frames-sample"
VERDICTS="$SAMPLES/verdicts.json"
SAMPLE_WIDTH=${SAMPLE_WIDTH:-360}

DECK_INDEX=${DECK_INDEX:-1}
PROGRESSIONS=(0 0.25 0.5 0.75 1 -0.5)

mkdir -p "$FRAMES" "$SAMPLES"
rm -f "$SAMPLES"/*.png

results=()

for p in "${PROGRESSIONS[@]}"; do
    slug="deck${DECK_INDEX}_p${p//./_}"
    slug="${slug//-/m}"
    first="$FRAMES/${slug}_a.png"
    second="$FRAMES/${slug}_b.png"

    "$HARNESS_DIR/capture.sh" "$DECK_INDEX" "$p" "$first"
    "$HARNESS_DIR/capture.sh" "$DECK_INDEX" "$p" "$second"

    sha_a=$(shasum -a 256 "$first" | cut -d' ' -f1)
    sha_b=$(shasum -a 256 "$second" | cut -d' ' -f1)
    if [[ $sha_a == "$sha_b" ]]; then
        determinism='{"identical_bytes": true, "differing_pixels": 0}'
    else
        determinism=$(python3 "$HARNESS_DIR/pngframe.py" diff "$first" "$second" || true)
        determinism=$(python3 -c '
import json, sys
detail = json.loads(sys.argv[1])
detail["identical_bytes"] = False
print(json.dumps(detail))
' "$determinism")
    fi

    verdict_file="$FRAMES/${slug}.json"
    set +e
    (cd "$HARNESS_DIR" && python3 assert_slide.py --deck "$DECK_INDEX" --progress "$p" \
        --json "$verdict_file" "$first" >/dev/null)
    assert_status=$?
    set -e

    sips -Z "$SAMPLE_WIDTH" "$first" --out "$SAMPLES/${slug}.png" >/dev/null

    results+=("$(python3 -c '
import json, sys
verdict = json.load(open(sys.argv[1]))
verdict["sha256"] = {"capture_a": sys.argv[2], "capture_b": sys.argv[3]}
verdict["determinism"] = json.loads(sys.argv[4])
verdict["frame"] = sys.argv[5]
print(json.dumps(verdict))
' "$verdict_file" "$sha_a" "$sha_b" "$determinism" "frames/${slug}_a.png")")

    printf '[spike] p=%-5s assert=%s determinism=%s\n' \
        "$p" "$([[ $assert_status -eq 0 ]] && echo pass || echo FAIL)" \
        "$([[ $sha_a == "$sha_b" ]] && echo pass || echo FAIL)" >&2
done

printf '%s\n' "${results[@]}" | python3 -c '
import json, sys
frames = [json.loads(line) for line in sys.stdin if line.strip()]
summary = {
    "frames": frames,
    "pass": all(f["pass"] and f["determinism"]["differing_pixels"] == 0 for f in frames),
}
print(json.dumps(summary, indent=2))
' >"$VERDICTS"

python3 - "$VERDICTS" <<'PY'
import json, sys
summary = json.load(open(sys.argv[1]))
print(f"{'p':>6} {'expected':>10} {'measured':>10} {'error':>7}  {'assert':<7} determinism")
for frame in summary["frames"]:
    expected = frame["expected"]["boundary_px"]
    measured = frame["measured"]["boundary_px"]
    error = frame["measured"].get("boundary_error_px")
    fmt = lambda v: "-" if v is None else f"{v:.2f}"
    print(f"{frame['progress']:>6} {fmt(expected):>10} {fmt(measured):>10} {fmt(error):>7}  "
          f"{'pass' if frame['pass'] else 'FAIL':<7} "
          f"{'pass' if frame['determinism']['differing_pixels'] == 0 else 'FAIL'}")
print("overall:", "PASS" if summary["pass"] else "FAIL")
sys.exit(0 if summary["pass"] else 1)
PY
