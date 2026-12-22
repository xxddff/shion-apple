#!/usr/bin/env bash
set -euo pipefail

if [[ "${CAPTURE_SCREENSHOTS:-false}" == true ]]; then
  export SHION_RENDER_SNAPSHOTS_DIR="$RUNNER_TEMP/shion-ui-screenshots"
  mkdir -p "$SHION_RENDER_SNAPSHOTS_DIR"
fi
args=(--parallel)
if [[ -n "${SWIFT_FILTER:-}" ]]; then
  args+=(--filter "$SWIFT_FILTER")
fi
log="$RUNNER_TEMP/swift-tests.log"
swift test "${args[@]}" 2>&1 | tee "$log"

# SwiftPM can exit successfully for an empty selection. Check the actual XCTest progress.
python3 - "$log" <<'PY'
import os, re, sys
from pathlib import Path
lines = Path(sys.argv[1]).read_text()
cases = re.findall(r"\[\d+/\d+\] Testing (\w+\.\w+/\w+)", lines)
pattern = os.environ.get("SWIFT_FILTER", "")
if not cases or not all(re.search(pattern, c) for c in cases):
    sys.exit("No matching Swift tests, or the executed tests did not match the requested filter.")
print(f"Verified {len(cases)} Swift tests")
with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
    print(f"### {len(cases)} Swift tests passed", file=out)
    if pattern:
        for case in cases:
            print(f"- `{case}`", file=out)
PY
